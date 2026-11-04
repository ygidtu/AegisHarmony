// 标准 Base64（带 padding）。纯实现，避免依赖 @kit（便于 Node 侧逐位验证）。
// 对齐 Android com.beemdevelopment.aegis.encoding.Base64。

import { EncodingError } from './base32';

const CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function charToVal(c: string): number {
  const i = CHARS.indexOf(c);
  if (i < 0) {
    throw new EncodingError(`illegal base64 char: ${c}`);
  }
  return i;
}

export function b64Encode(b: Uint8Array): string {
  let out = '';
  let i = 0;
  const len = b.length;
  while (i < len) {
    const c0 = b[i++] & 0xff;
    if (i === len) {
      out += CHARS.charAt(c0 >> 2);
      out += CHARS.charAt((c0 << 4) & 0x3f);
      out += '==';
      break;
    }
    const c1 = b[i++] & 0xff;
    if (i === len) {
      out += CHARS.charAt(c0 >> 2);
      out += CHARS.charAt(((c0 << 4) | (c1 >> 4)) & 0x3f);
      out += CHARS.charAt((c1 << 2) & 0x3f);
      out += '=';
      break;
    }
    const c2 = b[i++] & 0xff;
    out += CHARS.charAt(c0 >> 2);
    out += CHARS.charAt(((c0 << 4) | (c1 >> 4)) & 0x3f);
    out += CHARS.charAt(((c1 << 2) | (c2 >> 6)) & 0x3f);
    out += CHARS.charAt(c2 & 0x3f);
  }
  return out;
}

export function b64Decode(s: string): Uint8Array {
  // 去除 padding 与换行
  let input = '';
  for (let k = 0; k < s.length; k++) {
    const c = s.charAt(k);
    if (c === '\n' || c === '\r') {
      continue;
    }
    if (c === '=') {
      break;
    }
    input += c;
  }
  const out: number[] = [];
  let bits = 0;
  let value = 0;
  for (let k = 0; k < input.length; k++) {
    value = (value << 6) | charToVal(input.charAt(k));
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push((value >> bits) & 0xff);
    }
  }
  return Uint8Array.from(out);
}
