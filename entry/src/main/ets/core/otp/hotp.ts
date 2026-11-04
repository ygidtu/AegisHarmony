// HOTP（RFC 4226）——严格对齐 Android crypto/otp/HOTP.java + OTP.java。
// 关键点：
//  1) counter 以 8 字节大端传入 HMAC。
//  2) offset = hash[len-1] & 0xf；读取 4 字节，首字节 & 0x7f（31 位 binary）。
//  3) 显示码 = (int)binary % (int)Math.pow(10, digits)，补零到 digits。
//     digits=10 时 Java (int)1e10 溢出为 1410065408 —— 必须逐位复刻（契约 §4.1-8）。

import { CryptoPrimitives } from '../crypto/primitives';
import { SymKey } from '../crypto/keys';
import { HashAlg } from '../crypto/hmac';
import { u64BE, pow10Int, int32 } from '../util/bytes';

/** 返回未截断的 31 位 binary code（Steam 需要它，不经 %10^digits） */
export async function hotpBinary(
  prims: CryptoPrimitives, secret: Uint8Array, algo: HashAlg, counter: number
): Promise<number> {
  const key = new SymKey('HMAC', secret);
  const h = await prims.hmac(algo, key, u64BE(counter));
  const off = h[h.length - 1] & 0x0f;
  return ((h[off] & 0x7f) << 24)
    | ((h[off + 1] & 0xff) << 16)
    | ((h[off + 2] & 0xff) << 8)
    | (h[off + 3] & 0xff);
}

/** 复刻 Java OTP.toString()（含 digits=10 的 int 溢出行为） */
export function formatDecimal(binary: number, digits: number): string {
  const mod = pow10Int(digits);
  let code = mod === 0 ? binary : int32(binary) % mod;
  if (code < 0) {
    code = -code;
  }
  let s = code.toString();
  while (s.length < digits) {
    s = '0' + s;
  }
  return s;
}

export async function hotp(
  prims: CryptoPrimitives, secret: Uint8Array, algo: HashAlg, digits: number, counter: number
): Promise<string> {
  const binary = await hotpBinary(prims, secret, algo, counter);
  return formatDecimal(binary, digits);
}
