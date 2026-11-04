// Base32（RFC 4648 字母表，大写、无 padding）。对齐 Android com.beemdevelopment.aegis.encoding.Base32。
// 解码容忍空格与 '-'，大小写不敏感；非法字符抛错。

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export class EncodingError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'EncodingError';
  }
}

export function base32Decode(s: string): Uint8Array {
  let cleaned = '';
  for (let i = 0; i < s.length; i++) {
    const c = s.charAt(i);
    if (c === ' ' || c === '-') {
      continue;
    }
    cleaned += c.toUpperCase();
  }
  let bits = 0;
  let value = 0;
  const out: number[] = [];
  for (let i = 0; i < cleaned.length; i++) {
    const idx = ALPHABET.indexOf(cleaned.charAt(i));
    if (idx < 0) {
      throw new EncodingError(`illegal base32 char: ${cleaned.charAt(i)}`);
    }
    value = (value << 5) | idx;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.push((value >> bits) & 0xff);
    }
  }
  return Uint8Array.from(out);
}

export function base32Encode(data: Uint8Array): string {
  let out = '';
  let bits = 0;
  let value = 0;
  for (let i = 0; i < data.length; i++) {
    value = (value << 8) | (data[i] & 0xff);
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out += ALPHABET[(value >> bits) & 0x1f];
    }
  }
  if (bits > 0) {
    out += ALPHABET[(value << (5 - bits)) & 0x1f];
  }
  return out;
}
