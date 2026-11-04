// MOTP——对齐 Android crypto/otp/MOTP.java。
// toDigest = timeBasedCounter + Hex.encode(secret) + pin；MD5；hex 小写；取前 digits 位。
// 注意：secret 存为原始字节，参与摘要的是其 hex 编码字符串（小写）。

import { CryptoPrimitives } from '../crypto/primitives';
import { hexEncode } from '../encoding/hex';
import { utf8Encode } from '../util/bytes';

export async function motp(
  prims: CryptoPrimitives, secret: Uint8Array, digits: number,
  period: number, pin: string, seconds: number
): Promise<string> {
  const counter = Math.floor(seconds / period);
  const toDigest = counter.toString() + hexEncode(secret) + pin;
  const digest = await prims.md5(utf8Encode(toDigest));
  return hexEncode(digest).substring(0, digits);
}
