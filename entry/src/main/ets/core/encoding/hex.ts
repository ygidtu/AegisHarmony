// Hex 编解码。编码小写；解码容忍大写与前导 0x 由调用方保证。对齐 Android Hex.java。

import { EncodingError } from './base32';

const HEX_CHARS = '0123456789abcdef';

export function hexEncode(b: Uint8Array): string {
  let out = '';
  for (let i = 0; i < b.length; i++) {
    const v = b[i] & 0xff;
    out += HEX_CHARS.charAt((v >> 4) & 0xf);
    out += HEX_CHARS.charAt(v & 0xf);
  }
  return out;
}

export function hexDecode(s: string): Uint8Array {
  const clean = s.toLowerCase();
  if (clean.length % 2 !== 0) {
    throw new EncodingError('hex length must be even');
  }
  const out = new Uint8Array(clean.length / 2);
  for (let i = 0; i < out.length; i++) {
    const hi = HEX_CHARS.indexOf(clean.charAt(i * 2));
    const lo = HEX_CHARS.indexOf(clean.charAt(i * 2 + 1));
    if (hi < 0 || lo < 0) {
      throw new EncodingError(`illegal hex char at ${i * 2}`);
    }
    out[i] = (hi << 4) | lo;
  }
  return out;
}
