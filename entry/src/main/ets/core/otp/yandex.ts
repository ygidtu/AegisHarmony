// Yandex（YAOTP）——严格对齐 Android crypto/otp/YAOTP.java 与 otp/YandexInfo.java。
// 已由 Android YAOTPTest 5 条官方向量校准。
//
// 算法：
//   1) secret 校验长度 16 或 26（26 时截前 16 字节；26 需校验和——见 validateSecret）
//   2) keyHash = SHA-256( pin ‖ secret )            （注意 PIN 在前！）
//   3) 若 keyHash[0] == 0，去掉首字节
//   4) periodHash = HmacSHA256(keyHash, counter8BE)  （Android 传 otpAlgo="HmacSHA256"）
//   5) offset = periodHash[len-1] & 0xf；periodHash[offset] &= 0x7f
//   6) otp = BIG_ENDIAN 读 8 字节 long（getLong(offset)）
//   7) code = otp % 26^digits；从高位向低位填 'a' + code%26
//
// 注意第 6 步是 8 字节 long，超出 JS number 安全整数范围 -> 用 BigInt。

import { CryptoPrimitives } from '../crypto/primitives';
import { SymKey } from '../crypto/keys';
import { u64BE, utf8Encode, concatBytes } from '../util/bytes';

export class YandexError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'YandexError';
  }
}

export const YANDEX_SECRET_LENGTH = 16;
export const YANDEX_SECRET_FULL_LENGTH = 26;

/** 对齐 YandexInfo.parseSecret：先校验（16/26 长度 + 26 的 CRC），再截前 16 字节 */
export function yandexParseSecret(secret: Uint8Array): Uint8Array {
  yandexValidateSecret(secret);
  if (secret.length === YANDEX_SECRET_FULL_LENGTH) {
    return secret.slice(0, YANDEX_SECRET_LENGTH);
  }
  return secret;
}

function yandexValidateLength(secret: Uint8Array): void {
  if (secret.length !== YANDEX_SECRET_LENGTH && secret.length !== YANDEX_SECRET_FULL_LENGTH) {
    throw new YandexError(`Invalid Yandex secret length: ${secret.length} bytes`);
  }
}

/** 解析期长度+校验和验证（对齐 Android YandexInfo 构造 -> OtpInfo.fromJson 抛出） */
export function yandexValidateForParse(secret: Uint8Array): void {
  yandexValidateSecret(secret);
}

/**
 * 对齐 YandexInfo.validateSecret：26 字节 secret 带 CRC 校验和（QR 来源的 16 字节无校验）。
 * 移植自 Android（KeeYaOtp 算法）。校验失败抛 YandexError。
 */
export function yandexValidateSecret(secret: Uint8Array): void {
  yandexValidateLength(secret);
  if (secret.length === YANDEX_SECRET_LENGTH) {
    return;
  }
  const originalChecksum = (((secret[secret.length - 2] & 0x0f) << 8) | (secret[secret.length - 1] & 0xff)) & 0xffff;

  let accum = 0;
  let accumBits = 0;
  let inputTotalBitsAvailable = secret.length * 8 - 12;
  let inputIndex = 0;
  let inputBitsAvailable = 8;

  while (inputTotalBitsAvailable > 0) {
    let requiredBits = 13 - accumBits;
    if (inputTotalBitsAvailable < requiredBits) {
      requiredBits = inputTotalBitsAvailable;
    }
    while (requiredBits > 0) {
      const curInput = (secret[inputIndex] & ((1 << inputBitsAvailable) - 1)) & 0xff;
      const bitsToRead = Math.min(requiredBits, inputBitsAvailable);
      accum = ((accum << bitsToRead) | (curInput >> (inputBitsAvailable - bitsToRead))) & 0xffff;
      inputTotalBitsAvailable -= bitsToRead;
      requiredBits -= bitsToRead;
      inputBitsAvailable -= bitsToRead;
      accumBits += bitsToRead;
      if (inputBitsAvailable === 0) {
        inputIndex += 1;
        inputBitsAvailable = 8;
      }
    }
    if (accumBits === 13) {
      accum ^= 0b1_1000_1111_0011;
    }
    accumBits = 16 - numberOfLeadingZeros16(accum);
  }

  if (accum !== originalChecksum) {
    throw new YandexError('Yandex secret checksum invalid');
  }
}

function numberOfLeadingZeros16(value: number): number {
  if (value === 0) {
    return 16;
  }
  let n = 0;
  let v = value & 0xffff;
  if ((v & 0xff00) === 0) {
    n += 8;
    v = (v << 8) & 0xffff;
  }
  if ((v & 0xf000) === 0) {
    n += 4;
    v = (v << 4) & 0xffff;
  }
  if ((v & 0xc000) === 0) {
    n += 2;
    v = (v << 2) & 0xffff;
  }
  if ((v & 0x8000) === 0) {
    n += 1;
  }
  return n;
}

export async function yandex(
  prims: CryptoPrimitives, secretRaw: Uint8Array, pin: string, digits: number,
  period: number, seconds: number
): Promise<string> {
  const secret = yandexParseSecret(secretRaw);
  const pinWithHash = concatBytes(utf8Encode(pin), secret); // PIN 在前
  let keyHash = await prims.sha256(pinWithHash);
  if (keyHash[0] === 0) {
    keyHash = keyHash.slice(1);
  }
  const counter = Math.floor(seconds / period);
  const periodHash = await prims.hmac('SHA256', new SymKey('HMAC', keyHash), u64BE(counter));
  const off = periodHash[periodHash.length - 1] & 0x0f;
  periodHash[off] &= 0x7f;
  // 8 字节大端 long
  let otp = BigInt(0);
  for (let i = 0; i < 8; i++) {
    otp = (otp << BigInt(8)) | BigInt(periodHash[off + i] & 0xff);
  }
  const base = BigInt(26);
  let code = otp % powInt(base, digits);
  const chars: string[] = new Array(digits);
  for (let i = digits - 1; i >= 0; i--) {
    chars[i] = String.fromCharCode(0x61 + Number(code % base));
    code = code / base;
  }
  return chars.join('');
}

function powInt(base: bigint, exp: number): bigint {
  let r = BigInt(1);
  for (let i = 0; i < exp; i++) {
    r = r * base;
  }
  return r;
}
