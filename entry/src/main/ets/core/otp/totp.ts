// TOTP（RFC 6238）——对齐 Android crypto/otp/TOTP.java。
// counter = floor(seconds / period)。只接受 epoch 秒，绝不使用本地时区（契约 §8.3）。

import { CryptoPrimitives } from '../crypto/primitives';
import { HashAlg } from '../crypto/hmac';
import { hotpBinary, formatDecimal } from './hotp';

export async function totp(
  prims: CryptoPrimitives, secret: Uint8Array, algo: HashAlg, digits: number,
  period: number, seconds: number
): Promise<string> {
  const counter = Math.floor(seconds / period);
  const binary = await hotpBinary(prims, secret, algo, counter);
  return formatDecimal(binary, digits);
}
