// 字节工具：UTF-8、拼接、u64 大端 counter、32 位溢出算术（复刻 Java int）。

export function utf8Encode(s: string): Uint8Array {
  const out: number[] = [];
  let i = 0;
  while (i < s.length) {
    const c = s.codePointAt(i) as number;
    if (c > 0xffff) {
      i++;
    }
    if (c < 0x80) {
      out.push(c);
    } else if (c < 0x800) {
      out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    } else if (c < 0x10000) {
      out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    } else {
      out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
    i++;
  }
  return Uint8Array.from(out);
}

export function utf8Decode(b: Uint8Array): string {
  let s = '';
  let i = 0;
  while (i < b.length) {
    const c0 = b[i] & 0xff;
    let cp = c0;
    if (c0 < 0x80) {
      i += 1;
    } else if (c0 >= 0xc0 && c0 < 0xe0) {
      cp = ((c0 & 0x1f) << 6) | (b[i + 1] & 0x3f);
      i += 2;
    } else if (c0 >= 0xe0 && c0 < 0xf0) {
      cp = ((c0 & 0x0f) << 12) | ((b[i + 1] & 0x3f) << 6) | (b[i + 2] & 0x3f);
      i += 3;
    } else {
      cp = ((c0 & 0x07) << 18) | ((b[i + 1] & 0x3f) << 12) | ((b[i + 2] & 0x3f) << 6) | (b[i + 3] & 0x3f);
      i += 4;
    }
    s += String.fromCodePoint(cp);
  }
  return s;
}

export function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

// 8 字节大端 counter（对齐 Android ByteBuffer.putLong）。
// counter < 2^53 时用除法精确分解（TOTP/HOTP 实际范围远小于此）。
export function u64BE(counter: number): Uint8Array {
  const out = new Uint8Array(8);
  let rem = counter;
  for (let k = 7; k >= 0; k--) {
    out[k] = Math.floor(rem % 256);
    rem = Math.floor(rem / 256);
  }
  return out;
}

// 复刻 Java: (int) Math.pow(10, digits) 的 32 位溢出行为（digits=10 时 10^10 溢出）。
// 上游 OTP.toString(): int code = _code % (int) Math.pow(10, _digits)
export function pow10Int(digits: number): number {
  let x = 1;
  for (let i = 0; i < digits; i++) {
    x = Math.imul(x, 10); // int32 乘法，逐位等同 Java
  }
  return x;
}

// 复刻 Java int 截断：long -> int 取低 32 位（有符号）。
export function int32(x: number): number {
  return x | 0;
}

export function nowEpochSeconds(): number {
  return Math.floor(Date.now() / 1000);
}
