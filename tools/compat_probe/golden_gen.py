#!/usr/bin/env python3
"""
AegisHarmony golden 测试向量生成器（M1 移植契约）

权威算法来源：本地 Android 参考仓库 `Aegis/`（只读）：
  - crypto/otp/{HOTP,TOTP,MOTP,YAOTP,OTP}.java
  - otp/{OtpInfo,SteamInfo,YandexInfo,MotpInfo,TotpInfo}.java
  - vault/{Vault,VaultEntry}.java（迁移逻辑）
  - crypto/CryptoUtils.java（旧密码 toBytesOld bug）

本脚本产出的向量必须被 ArkTS `core/` 逐位复现。Yandex 已用 Android
YAOTPTest 5 条官方向量校准（原型旧实现错误，已修正为 PIN‖secret）。
"""

import base64
import hashlib
import hmac
import json
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REF = ROOT / "reference"
OUT = Path(__file__).resolve().parent / "golden_vectors_full.json"

# ---------------------------------------------------------------------------
# 编码
# ---------------------------------------------------------------------------
B32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"


def base32_decode(s: str) -> bytes:
    s = s.replace(" ", "").replace("-", "").upper()
    bits = value = 0
    out = bytearray()
    for ch in s:
        if ch not in B32:
            raise ValueError(f"illegal base32 char: {ch}")
        value = (value << 5) | B32.index(ch)
        bits += 5
        if bits >= 8:
            bits -= 8
            out.append((value >> bits) & 0xFF)
    return bytes(out)


def base32_encode(data: bytes) -> str:
    out = ""
    bits = value = 0
    for b in data:
        value = (value << 8) | b
        bits += 8
        while bits >= 5:
            bits -= 5
            out += B32[(value >> bits) & 0x1F]
    if bits > 0:
        out += B32[(value << (5 - bits)) & 0x1F]
    return out


def hex_encode(b: bytes) -> str:
    return b.hex()


# ---------------------------------------------------------------------------
# 加密
# ---------------------------------------------------------------------------
SCRYPT_MAXMEM = 64 * 1024 * 1024


def scrypt_kdf(password: str, salt: bytes, n: int, r: int, p: int, dklen: int = 32) -> bytes:
    return hashlib.scrypt(password.encode("utf-8"), salt=salt, n=n, r=r, p=p,
                          dklen=dklen, maxmem=SCRYPT_MAXMEM)


def aes_gcm_decrypt(key: bytes, iv: bytes, ct: bytes, tag: bytes) -> bytes:
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    c = Cipher(algorithms.AES(key), modes.GCM(iv, tag))
    d = c.decryptor()
    return d.update(ct) + d.finalize()


# ---------------------------------------------------------------------------
# OTP（严格对齐 Android）
# ---------------------------------------------------------------------------
STEAM_ALPHABET = "23456789BCDFGHJKMNPQRTVWXY"  # 26 chars


def _hmac(algo: str, key: bytes, msg: bytes) -> bytes:
    m = {"SHA1": hashlib.sha1, "SHA256": hashlib.sha256, "SHA512": hashlib.sha512}[algo]
    return hmac.new(key, msg, m).digest()


def hotp(secret: bytes, counter: int, algo: str = "SHA1", digits: int = 6) -> str:
    h = _hmac(algo, secret, struct.pack(">Q", counter))
    off = h[-1] & 0xF
    binary = ((h[off] & 0x7F) << 24 | (h[off + 1] & 0xFF) << 16
              | (h[off + 2] & 0xFF) << 8 | (h[off + 3] & 0xFF))
    return str(binary % (10 ** digits)).zfill(digits)


def totp(secret: bytes, ts: int, period: int = 30, algo: str = "SHA1", digits: int = 6) -> str:
    return hotp(secret, ts // period, algo, digits)


def steam(secret: bytes, ts: int, period: int = 30, digits: int = 5, algo: str = "SHA1") -> str:
    # Android: TOTP.generateOTP(...) 得到 31-bit _code，再 toSteamString()（不再 %10^d）
    h = _hmac(algo, secret, struct.pack(">Q", ts // period))
    off = h[-1] & 0xF
    code = ((h[off] & 0x7F) << 24 | (h[off + 1] & 0xFF) << 16
            | (h[off + 2] & 0xFF) << 8 | (h[off + 3] & 0xFF))
    res = ""
    for _ in range(digits):
        res += STEAM_ALPHABET[code % 26]
        code //= 26
    return res


def motp(secret: bytes, pin: str, ts: int, period: int = 10, digits: int = 6) -> str:
    counter = ts // period
    to_digest = f"{counter}{secret.hex()}{pin}"
    d = hashlib.md5(to_digest.encode("utf-8")).hexdigest()
    return d[:digits]


def yandex_parse_secret(secret: bytes) -> bytes:
    if len(secret) not in (16, 26):
        raise ValueError(f"invalid yandex secret length {len(secret)}")
    return secret[:16] if len(secret) == 26 else secret


def yandex(secret_b32: str, pin: str, ts: int, period: int = 30, digits: int = 8) -> str:
    # 对齐 YAOTP.java
    secret = yandex_parse_secret(base32_decode(secret_b32))
    keyhash = hashlib.sha256(pin.encode("utf-8") + secret).digest()
    if keyhash[0] == 0:
        keyhash = keyhash[1:]
    ph = bytearray(_hmac("SHA256", keyhash, struct.pack(">Q", ts // period)))
    off = ph[-1] & 0xF
    ph[off] &= 0x7F
    otp = int.from_bytes(ph[off:off + 8], "big")
    code = otp % (26 ** digits)
    chars = [""] * digits
    for i in range(digits - 1, -1, -1):
        chars[i] = chr(ord("a") + code % 26)
        code //= 26
    return "".join(chars)


# ---------------------------------------------------------------------------
# Vault 解密
# ---------------------------------------------------------------------------
def decrypt_vault(path: Path, password: str):
    data = json.loads(path.read_text(encoding="utf-8"))
    header = data["header"]
    db_bytes = base64.b64decode(data["db"])
    master_key = None
    used_slot = None
    for slot in header.get("slots") or []:
        if slot.get("type") != 1:
            continue
        derived = scrypt_kdf(password, bytes.fromhex(slot["salt"]), slot["n"], slot["r"], slot["p"])
        try:
            mk = aes_gcm_decrypt(derived, bytes.fromhex(slot["key_params"]["nonce"]),
                                 bytes.fromhex(slot["key"]), bytes.fromhex(slot["key_params"]["tag"]))
        except Exception:
            continue
        if len(mk) == 32:
            master_key, used_slot = mk, slot
            break
    if master_key is None:
        raise ValueError("no usable password slot")
    pt = aes_gcm_decrypt(master_key, bytes.fromhex(header["params"]["nonce"]),
                         db_bytes, bytes.fromhex(header["params"]["tag"]))
    return json.loads(pt.decode("utf-8")), master_key, used_slot


# ---------------------------------------------------------------------------
# 组装 golden
# ---------------------------------------------------------------------------
def main():
    RFC_SECRET = b"12345678901234567890"
    RFC_SECRET32 = b"12345678901234567890123456789012"
    RFC_SECRET64 = b"1234567890123456789012345678901234567890123456789012345678901234"

    g = {}

    # encoding
    sample = bytes(range(0, 20))
    g["encoding"] = {
        "base32_roundtrip": base32_encode(base32_decode("AAAQEA777Y")) == "AAAQEA777Y",
        "base32_decode_hex": hex_encode(base32_decode("JBSWY3DPEHPK3PXP")),
        "base32_encode": base32_encode(b"Hello!"),
        "base32_tolower": hex_encode(base32_decode("jbsw y3dp-ehpk3pxp")),
        "hex_sample": hex_encode(bytes.fromhex("DeAdBeEf")),
    }

    # HOTP RFC 4226
    g["hotp_rfc4226"] = [hotp(RFC_SECRET, i) for i in range(10)]

    # TOTP RFC 6238 (8 digits)
    totp_cases = [
        (59, "SHA1", RFC_SECRET), (59, "SHA256", RFC_SECRET32), (59, "SHA512", RFC_SECRET64),
        (1111111109, "SHA1", RFC_SECRET), (1111111109, "SHA256", RFC_SECRET32), (1111111109, "SHA512", RFC_SECRET64),
        (1111111111, "SHA1", RFC_SECRET), (1234567890, "SHA256", RFC_SECRET32), (2000000000, "SHA512", RFC_SECRET64),
    ]
    g["totp_rfc6238"] = [{"ts": ts, "algo": a, "code": totp(s, ts, 30, a, 8)} for ts, a, s in totp_cases]

    # Steam（Android 无专测，用固定 secret+ts 由 ArkTS/Node 与 Python 交叉复现）
    g["steam"] = [{"ts": 1641559648, "secret_b32": "JBSWY3DPEHPK3PXP", "code": steam(base32_decode("JBSWY3DPEHPK3PXP"), 1641559648)}]

    # MOTP（Android MOTPTest 官方向量）
    motp_vectors = [
        (165892298, "e7d8b6", "1234", "e3152afee62599c8"),
        (123456789, "4ebfb2", "1234", "e3152afee62599c8"),
        (165954002 * 10, "ced7b1", "9999", "bbb1912bb5c515be"),
        (165954002 * 10 + 2, "ced7b1", "9999", "bbb1912bb5c515be"),
        (165953987 * 10, "1a14f8", "9999", "bbb1912bb5c515be"),
        (165953987 * 10 + 8, "1a14f8", "9999", "bbb1912bb5c515be"),
    ]
    g["motp_android"] = []
    for ts, expected, pin, secret_hex in motp_vectors:
        got = motp(bytes.fromhex(secret_hex), pin, ts)
        g["motp_android"].append({"ts": ts, "pin": pin, "secret_hex": secret_hex,
                                  "expected": expected, "got": got, "ok": got == expected})

    # Yandex（Android YAOTPTest 官方向量）
    ya_vectors = [
        ("5239", "6SB2IKNM6OBZPAVBVTOHDKS4FAAAAAAADFUTQMBTRY", 1641559648, "umozdicq"),
        ("7586", "LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI", 1581064020, "oactmacq"),
        ("7586", "LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI", 1581090810, "wemdwrix"),
        ("5210481216086702", "JBGSAU4G7IEZG6OY4UAXX62JU4AAAAAAHTSG4HXU3M", 1581091469, "dfrpywob"),
        ("5210481216086702", "JBGSAU4G7IEZG6OY4UAXX62JU4AAAAAAHTSG4HXU3M", 1581093059, "vunyprpd"),
    ]
    g["yandex_android"] = []
    for pin, sec, ts, expected in ya_vectors:
        got = yandex(sec, pin, ts)
        g["yandex_android"].append({"pin": pin, "secret_b32": sec, "ts": ts,
                                    "expected": expected, "got": got, "ok": got == expected})

    # scrypt RFC 7914
    g["scrypt"] = [
        {"pw": "", "salt": "", "n": 16, "r": 1, "p": 1, "dklen": 64,
         "hex": scrypt_kdf("", bytes(), 16, 1, 1, 64).hex()},
        {"pw": "password", "salt": "NaCl", "n": 1024, "r": 8, "p": 16, "dklen": 64,
         "hex": scrypt_kdf("password", b"NaCl", 1024, 8, 16, 64).hex()},
    ]

    # fixture 解密
    enc = REF / "aegis_encrypted.json"
    content, mk, slot = decrypt_vault(enc, "test")
    g["fixture_encrypted"] = {
        "content_version": content["version"],
        "entry_count": len(content["entries"]),
        "master_key_hex_len": len(mk),
        "slot_scrypt": {"n": slot["n"], "r": slot["r"], "p": slot["p"]},
        "entries": [{"type": e["type"], "uuid": e.get("uuid"), "issuer": e["issuer"],
                     "name": e["name"], "algo": e["info"].get("algo"), "digits": e["info"].get("digits")}
                    for e in content["entries"]],
    }

    # 明文 v1 fixture
    plain = json.loads((REF / "aegis_plain.json").read_text())
    g["fixture_plain_v1"] = {
        "content_version": plain["db"]["version"],
        "entry_count": len(plain["db"]["entries"]),
        "has_groups": "groups" in plain["db"],
        "entry0_keys": sorted(plain["db"]["entries"][0].keys()),
    }

    # 旧 group v2 fixture（迁移预期）
    v2 = json.loads((REF / "aegis_plain_grouped_v2.json").read_text())
    entries = v2["db"]["entries"]
    group_names = sorted({e.get("group") for e in entries if e.get("group")})
    g["fixture_v2_migration"] = {
        "content_version": v2["db"]["version"],
        "entry_count": len(entries),
        "old_group_names": group_names,
        "distinct_group_count_expected": len(group_names),
        "entry0_group_field": entries[0].get("group"),
    }

    # 全部 OTP 交叉校验标记
    g["_selfcheck"] = {
        "hotp_ok": g["hotp_rfc4226"] == ["755224", "287082", "359152", "969429", "338314",
                                          "254676", "287922", "162583", "399871", "520489"],
        "motp_all_ok": all(x["ok"] for x in g["motp_android"]),
        "yandex_all_ok": all(x["ok"] for x in g["yandex_android"]),
    }

    OUT.write_text(json.dumps(g, indent=2, ensure_ascii=False))
    print("WROTE", OUT)
    print("selfcheck:", g["_selfcheck"])
    print("steam sample:", g["steam"])
    assert g["_selfcheck"]["hotp_ok"] and g["_selfcheck"]["motp_all_ok"] and g["_selfcheck"]["yandex_all_ok"]
    print("ALL AUTHORITATIVE VECTORS PASS")


if __name__ == "__main__":
    main()
