#!/usr/bin/env python3
"""
AegisHarmony 兼容性原型验证（离线、可移植）

目标：在 DevEco/ArkTS 到位之前，用纯 Python 锁定 M1 最危险的兼容性算法：
  1) 编码：Base32 / Hex / Base64
  2) 加密：scrypt(N=32768,r=8,p=1) + AES-256-GCM，解密真实 fixture aegis_encrypted.json(密码 test)
  3) OTP：TOTP/HOTP(RFC 4226/6238 官方向量) + Steam/MOTP/Yandex(按契约实现，待 Android golden 比对)

本脚本不是 ArkTS 交付物，而是“golden 向量生成器 + 算法正确性证明”。
ArkTS 实现必须复现这里产出的向量，才算通过 M1。

依赖：仅 cryptography（venv 内）。scrypt 用标准库 hashlib。
"""

import base64
import hashlib
import hmac
import json
import struct
import sys
from pathlib import Path

try:
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
except ImportError:
    sys.exit("请先安装 cryptography：uv pip install cryptography")


# ---------------------------------------------------------------------------
# 1) 编码
# ---------------------------------------------------------------------------

BASE32_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"


def base32_decode(s: str) -> bytes:
    """Aegis secret：大写、通常无 padding。容忍空格与 '-'。"""
    s = s.replace(" ", "").replace("-", "").upper()
    bits = 0
    value = 0
    out = bytearray()
    for ch in s:
        if ch not in BASE32_ALPHABET:
            raise ValueError(f"非法 Base32 字符: {ch}")
        value = (value << 5) | BASE32_ALPHABET.index(ch)
        bits += 5
        if bits >= 8:
            bits -= 8
            out.append((value >> bits) & 0xFF)
    return bytes(out)


def base32_encode(data: bytes) -> str:
    out = ""
    bits = 0
    value = 0
    for b in data:
        value = (value << 8) | b
        bits += 8
        while bits >= 5:
            bits -= 5
            out += BASE32_ALPHABET[(value >> bits) & 0x1F]
    if bits > 0:
        out += BASE32_ALPHABET[(value << (5 - bits)) & 0x1F]
    return out


def hex_decode(s: str) -> bytes:
    return bytes.fromhex(s)


def hex_encode(b: bytes) -> str:
    return b.hex()


# ---------------------------------------------------------------------------
# 2) 加密
# ---------------------------------------------------------------------------

SCRYPT_MAXMEM = 64 * 1024 * 1024  # 64 MiB，覆盖 N=32768,r=8 (~32 MiB)


def scrypt_kdf(password: str, salt: bytes, n: int, r: int, p: int, dklen: int = 32) -> bytes:
    return hashlib.scrypt(
        password.encode("utf-8"),
        salt=salt,
        n=n,
        r=r,
        p=p,
        dklen=dklen,
        maxmem=SCRYPT_MAXMEM,
    )


def aes_gcm_decrypt(key: bytes, iv: bytes, ciphertext: bytes, tag: bytes) -> bytes:
    cipher = Cipher(algorithms.AES(key), modes.GCM(iv, tag))
    decryptor = cipher.decryptor()
    return decryptor.update(ciphertext) + decryptor.finalize()


def aes_gcm_encrypt(key: bytes, iv: bytes, plaintext: bytes):
    cipher = Cipher(algorithms.AES(key), modes.GCM(iv))
    encryptor = cipher.encryptor()
    ct = encryptor.update(plaintext) + encryptor.finalize()
    return ct, encryptor.tag


def decrypt_vault(vault_path: Path, password: str):
    """返回解密后的 content 对象（dict）。遍历所有 type=1 密码槽，含 is_backup。"""
    data = json.loads(vault_path.read_text(encoding="utf-8"))
    if data.get("version", 1) > 1:
        raise ValueError("顶层 version > 1，拒绝")
    header = data["header"]
    db_bytes = base64.b64decode(data["db"])

    master_key = None
    for slot in header.get("slots") or []:
        if slot.get("type") != 1:
            continue
        salt = hex_decode(slot["salt"])
        derived = scrypt_kdf(password, salt, slot["n"], slot["r"], slot["p"])
        enc_mk = hex_decode(slot["key"])
        iv = hex_decode(slot["key_params"]["nonce"])
        tag = hex_decode(slot["key_params"]["tag"])
        try:
            mk = aes_gcm_decrypt(derived, iv, enc_mk, tag)
        except Exception:
            continue
        if len(mk) == 32:
            master_key = mk
            break
    if master_key is None:
        raise ValueError("没有可用密码槽能解出 32 字节 masterKey（密码错误？）")

    iv = hex_decode(header["params"]["nonce"])
    tag = hex_decode(header["params"]["tag"])
    # Aegis 把 tag 单独存于 header.params.tag，db(Base64) 本身只是纯密文，末尾没有 tag
    ct = db_bytes
    pt = aes_gcm_decrypt(master_key, iv, ct, tag)
    return json.loads(pt.decode("utf-8"))


# ---------------------------------------------------------------------------
# 3) OTP
# ---------------------------------------------------------------------------

STEAM_ALPHABET = "23456789BCDFGHJKMNPQRTVWXY"


def _dynamic_truncate(hmac_result: bytes, digits: int) -> int:
    offset = hmac_result[-1] & 0x0F
    binary = (
        (hmac_result[offset] & 0x7F) << 24
        | (hmac_result[offset + 1] & 0xFF) << 16
        | (hmac_result[offset + 2] & 0xFF) << 8
        | (hmac_result[offset + 3] & 0xFF)
    )
    return binary % (10 ** digits)


def hotp(secret: bytes, counter: int, algo: str = "SHA1", digits: int = 6) -> str:
    msg = struct.pack(">Q", counter)
    h = hmac.new(secret, msg, algo).digest()
    return str(_dynamic_truncate(h, digits)).zfill(digits)


def totp(secret: bytes, timestamp: int = None, period: int = 30, algo: str = "SHA1", digits: int = 6) -> str:
    if timestamp is None:
        import time
        timestamp = int(time.time())
    counter = timestamp // period
    return hotp(secret, counter, algo, digits)


def steam_otp(secret: bytes, timestamp: int = None, period: int = 30) -> str:
    """Steam：5 位，字母表 STEAM_ALPHABET。按契约实现，待 Android golden 比对。"""
    if timestamp is None:
        import time
        timestamp = int(time.time())
    counter = timestamp // period
    msg = struct.pack(">Q", counter)
    h = hmac.new(secret, msg, "SHA1").digest()
    offset = h[-1] & 0x0F
    full = (
        (h[offset] & 0x7F) << 24
        | (h[offset + 1] & 0xFF) << 16
        | (h[offset + 2] & 0xFF) << 8
        | (h[offset + 3] & 0xFF)
    )
    # Steam 字母表 26 个字符 -> base-26
    code = ""
    for _ in range(5):
        code += STEAM_ALPHABET[full % 26]
        full //= 26
    return code


def motp_otp(secret_hex: str, pin: str, timestamp: int = None, period: int = 10, digits: int = 6) -> str:
    """MOTP：MD5(counter + hexLower(secret) + pin)，取前 digits 位。"""
    if timestamp is None:
        import time
        timestamp = int(time.time())
    counter = int(timestamp // period)
    digest_input = f"{counter}{secret_hex.lower()}{pin}"
    d = hashlib.md5(digest_input.encode("utf-8")).hexdigest()
    return d[:digits]


def yandex_otp(secret_hex: str, pin: str, timestamp: int = None, period: int = 30,
               digits: int = 8) -> str:
    """
    Yandex：按 COMPATIBILITY.md 契约描述实现，但缺少 Android 参考源码，
    故标记为 UNVERIFIED，需在 DevEco 到位后用 Android golden fixture 比对。
    """
    if timestamp is None:
        import time
        timestamp = int(time.time())
    counter = int(timestamp // period)
    secret = bytes.fromhex(secret_hex)
    # 契约要点：PIN 拼接 -> SHA-256 -> HMAC -> offset -> 8 字节读取前 mask 0x7f
    msg = secret + pin.encode("utf-8")
    h = hashlib.sha256(msg).digest()
    offset = h[-1] & 0x0F
    masked = bytearray(h)
    masked[offset] &= 0x7F
    code_int = (
        (masked[offset] << 24)
        | (masked[offset + 1] << 16)
        | (masked[offset + 2] << 8)
        | masked[offset + 3]
    )
    return str(code_int % (10 ** digits)).zfill(digits)


# ---------------------------------------------------------------------------
# 4) 测试与报告
# ---------------------------------------------------------------------------

def run_rfc_vectors():
    results = {"hotp": [], "totp": []}
    seed = b"12345678901234567890"
    # RFC 4226 HOTP，6 位（RFC 4226 Appendix D 标准向量）
    expected_hotp = ["755224", "287082", "359152", "969429", "338314",
                     "254676", "287922", "162583", "399871", "520489"]
    for c, exp in enumerate(expected_hotp):
        got = hotp(seed, c, "SHA1", 6)
        results["hotp"].append({"counter": c, "expected": exp, "got": got, "ok": got == exp})
    # RFC 6238 TOTP, SHA1, 8 digits, T=59
    exp_totp_59 = "94287082"
    got = totp(seed, timestamp=59, period=30, algo="SHA1", digits=8)
    results["totp"].append({"T": 59, "expected": exp_totp_59, "got": got, "ok": got == exp_totp_59})
    return results


def main():
    root = Path(__file__).resolve().parents[2]
    ref = root / "reference"
    report = {"encoding": {}, "crypto": {}, "otp_rfc": {}, "fixture": {}, "unverified": []}

    # 编码往返
    sample = b"\x00\x01\x02\x03\xff\xfe"
    b32 = base32_encode(sample)
    report["encoding"]["base32_roundtrip"] = base32_decode(b32) == sample
    report["encoding"]["base32_sample"] = b32

    # RFC 向量
    report["otp_rfc"] = run_rfc_vectors()
    hotp_ok = all(x["ok"] for x in report["otp_rfc"]["hotp"])
    totp_ok = all(x["ok"] for x in report["otp_rfc"]["totp"])
    report["otp_rfc"]["all_ok"] = hotp_ok and totp_ok

    # 解密真实 fixture（密码 test）
    enc = ref / "aegis_encrypted.json"
    dec_ok = False
    entries_summary = []
    if enc.exists():
        try:
            content = decrypt_vault(enc, "test")
            dec_ok = True
            report["crypto"]["decrypted_content_version"] = content.get("version")
            for e in content.get("entries", []):
                info = e.get("info", {})
                secret = base32_decode(info.get("secret", "")) if info.get("secret") else b""
                code = None
                try:
                    t = e.get("type")
                    if t == "totp":
                        code = totp(secret, period=info.get("period", 30),
                                   algo=info.get("algo", "SHA1"), digits=info.get("digits", 6))
                    elif t == "hotp":
                        code = hotp(secret, 0, info.get("algo", "SHA1"), info.get("digits", 6))
                    elif t == "steam":
                        code = steam_otp(secret, period=info.get("period", 30))
                except Exception:
                    code = "<err>"
                entries_summary.append({
                    "type": e.get("type"),
                    "issuer": e.get("issuer"),
                    "name": e.get("name"),
                    "algo": info.get("algo"),
                    "digits": info.get("digits"),
                    "sample_code": code,
                })
        except Exception as ex:
            report["crypto"]["error"] = str(ex)
    report["crypto"]["decrypt_aegis_encrypted_with_test"] = dec_ok
    report["fixture"]["entry_count"] = len(entries_summary)
    report["fixture"]["entries"] = entries_summary

    # 待 Android golden 比对的算法
    report["unverified"] = ["steam", "motp", "yandex"]

    # 输出
    print(json.dumps(report, ensure_ascii=False, indent=2))

    golden_path = Path(__file__).resolve().parent / "golden_vectors.json"
    golden_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"\n[golden] 已写入 {golden_path}")

    # 退出码
    ok = (report["encoding"]["base32_roundtrip"]
          and report["otp_rfc"]["all_ok"]
          and report["crypto"]["decrypt_aegis_encrypted_with_test"])
    print(f"\n[summary] base32={report['encoding']['base32_roundtrip']} "
          f"rfc_otp={report['otp_rfc']['all_ok']} "
          f"aesgcm_decrypt={report['crypto']['decrypt_aegis_encrypted_with_test']} "
          f"-> {'PASS' if ok else 'FAIL'}")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
