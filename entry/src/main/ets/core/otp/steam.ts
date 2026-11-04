// Steam ——对齐 Android SteamInfo.getOtp + OTP.toSteamString()。
// 关键：先用 TOTP 得到 31 位 binary（不做 %10^digits），再 base-26 取 5 位。
// 字母表 23456789BCDFGHJKMNPQRTVWXY（26 字符）；输出顺序为 code%26 依次 append。

import { CryptoPrimitives } from '../crypto/primitives';
import { HashAlg } from '../crypto/hmac';
import { hotpBinary } from './hotp';

const STEAM_ALPHABET = '23456789BCDFGHJKMNPQRTVWXY';

export async function steam(
  prims: CryptoPrimitives, secret: Uint8Array, algo: HashAlg, digits: number,
  period: number, seconds: number
): Promise<string> {
  const counter = Math.floor(seconds / period);
  const code = await hotpBinary(prims, secret, algo, counter);
  let res = '';
  let c = code;
  for (let i = 0; i < digits; i++) {
    res += STEAM_ALPHABET.charAt(c % 26);
    c = Math.floor(c / 26);
  }
  return res;
}
