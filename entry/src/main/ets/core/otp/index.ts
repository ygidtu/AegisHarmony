// OTP 工厂：按条目类型分发（对齐 Android OtpInfo.getOtp 分派）。
// MD5 修正已在 backup/parse 的 info 解析中完成（对齐 OtpInfo.fromJson），此处不重复。

import { CryptoPrimitives } from '../crypto/primitives';
import { VaultEntryModel, OtpInfoModel } from '../model/types';
import { HashAlg } from '../crypto/hmac';
import { totp } from './totp';
import { hotp } from './hotp';
import { steam } from './steam';
import { motp } from './motp';
import { yandex } from './yandex';
import { nowEpochSeconds } from '../util/bytes';

export class OtpError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'OtpError';
  }
}

/** 把模型/测试中的算法字符串收窄为 HMAC 允许的 HashAlg（供测试与高层工厂共用） */
export function toHashAlg(algo: string): HashAlg {
  if (algo === 'SHA1' || algo === 'SHA256' || algo === 'SHA512') {
    return algo as HashAlg;
  }
  // MOTP 的 MD5 不走 HMAC；非 MOTP 的 MD5 已在解析时修正为 SHA1
  throw new OtpError(`unsupported hmac algorithm: ${algo}`);
}

export interface OtpCode {
  code: string;
  period: number;   // 有效周期（秒），UI 倒计时用
}

export async function generateOtp(
  prims: CryptoPrimitives, entry: VaultEntryModel, seconds?: number
): Promise<OtpCode> {
  const t = seconds === undefined ? nowEpochSeconds() : seconds;
  const info: OtpInfoModel = entry.info;
  switch (entry.type) {
    case 'totp':
      return { code: await totp(prims, info.secret, toHashAlg(info.algo), info.digits, info.period, t), period: info.period };
    case 'hotp':
      return { code: await hotp(prims, info.secret, toHashAlg(info.algo), info.digits, info.counter), period: 0 };
    case 'steam':
      return { code: await steam(prims, info.secret, toHashAlg(info.algo), info.digits, info.period, t), period: info.period };
    case 'motp':
      return { code: await motp(prims, info.secret, info.digits, info.period, info.pin, t), period: info.period };
    case 'yandex':
      return { code: await yandex(prims, info.secret, info.pin, info.digits, info.period, t), period: info.period };
    default:
      throw new OtpError(`unsupported otp type: ${entry.type}`);
  }
}

/** HOTP 使用后递增 counter（对齐 Android 生成后 ++ 的行为） */
export function advanceHotpCounter(info: OtpInfoModel): void {
  info.counter = info.counter + 1;
}
