// otpauth:// URI -> VaultEntryModel（对齐 Android Aegis ImportOtpAuthUrisUseCase）。
// 支持 TOTP / HOTP / Steam / motp；yandex 与 otpauth-migration（Google 全量迁移 QR）暂不支持。

import { base32Decode } from '../encoding/base32';
import { VaultEntryModel, OtpInfoModel, OtpType, Algo } from '../model/types';
import { RandomSource, uuidV4 } from '../util/uuid';

export class UriError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'UriError';
  }
}

function pctDecode(s: string): string {
  try {
    return decodeURIComponent(s.replace(/\+/g, ' '));
  } catch (e) {
    return s;
  }
}

function parseIntStrict(s: string): number {
  if (!/^\d+$/.test(s)) {
    throw new UriError('invalid number: ' + s);
  }
  return Number.parseInt(s, 10);
}

export function parseOtpauthUri(uri: string, rand: RandomSource): VaultEntryModel {
  const trimmed = uri.trim();
  const lower = trimmed.toLowerCase();
  if (lower.indexOf('otpauth-migration://') === 0) {
    throw new UriError('Google 全量迁移二维码（otpauth-migration）暂未支持，请用单条 otpauth:// 链接');
  }
  if (lower.indexOf('otpauth://') !== 0) {
    throw new UriError('不是 otpauth:// 配置链接');
  }
  const rest = trimmed.substring(10);
  const q = rest.indexOf('?');
  const head = q >= 0 ? rest.substring(0, q) : rest;
  const query = q >= 0 ? rest.substring(q + 1) : '';

  const slash = head.indexOf('/');
  if (slash < 0) {
    throw new UriError('缺少类型/标签段');
  }
  const typeStr = head.substring(0, slash).toLowerCase();
  const label = pctDecode(head.substring(slash + 1));
  let issuer = '';
  let account = label;
  const colon = label.indexOf(':');
  if (colon >= 0) {
    issuer = label.substring(0, colon).trim();
    account = label.substring(colon + 1).trim();
  }

  const params: Map<string, string> = new Map<string, string>();
  if (query.length > 0) {
    for (const kv of query.split('&')) {
      if (kv.length === 0) {
        continue;
      }
      const eq = kv.indexOf('=');
      const k = eq >= 0 ? pctDecode(kv.substring(0, eq)).toLowerCase() : pctDecode(kv).toLowerCase();
      const v = eq >= 0 ? pctDecode(kv.substring(eq + 1)) : '';
      params.set(k, v);
    }
  }
  const issParam = params.get('issuer');
  if (issParam !== undefined && issParam.trim().length > 0) {
    issuer = issParam.trim();
  }

  let type: OtpType;
  if (typeStr === 'totp') {
    type = 'totp';
  } else if (typeStr === 'hotp') {
    type = 'hotp';
  } else if (typeStr === 'steam') {
    type = 'steam';
  } else if (typeStr === 'motp') {
    type = 'motp';
  } else {
    throw new UriError('不支持的类型: ' + typeStr);
  }

  const secretRaw = params.get('secret');
  if (secretRaw === undefined) {
    throw new UriError('缺少 secret 参数');
  }
  const secretClean = secretRaw.replace(/[ \-\r\n]/g, '').toUpperCase();
  let secretBytes: Uint8Array;
  try {
    secretBytes = base32Decode(secretClean);
  } catch (e) {
    throw new UriError('secret 不是合法的 Base32');
  }
  if (secretBytes.length === 0) {
    throw new UriError('secret 为空');
  }

  let algo: Algo = 'SHA1';
  const algoParam = params.get('algorithm');
  if (algoParam !== undefined) {
    const a = algoParam.toUpperCase();
    if (a === 'SHA1' || a === 'SHA256' || a === 'SHA512') {
      algo = a;
    } else {
      throw new UriError('不支持的 algorithm: ' + algoParam);
    }
  }

  let digits = 6;
  const digitsParam = params.get('digits');
  if (type === 'steam') {
    digits = 8;
  } else if (digitsParam !== undefined) {
    digits = parseIntStrict(digitsParam);
    if (digits < 5 || digits > 10) {
      throw new UriError('digits 需在 5-10 之间');
    }
  }

  let period = 30;
  if (type === 'motp') {
    period = 10;
  } else {
    const periodParam = params.get('period');
    if (periodParam !== undefined) {
      period = parseIntStrict(periodParam);
      if (period <= 0 || period > 300) {
        throw new UriError('period 非法');
      }
    }
  }

  let counter = 0;
  if (type === 'hotp') {
    const cParam = params.get('counter');
    if (cParam === undefined) {
      throw new UriError('hotp 缺少 counter');
    }
    counter = parseIntStrict(cParam);
    if (counter >= 2147483647) {
      throw new UriError('counter 过大');
    }
  }

  let pin = '';
  if (type === 'motp') {
    const pinParam = params.get('pin');
    if (pinParam === undefined || pinParam.length === 0) {
      throw new UriError('motp 缺少 pin');
    }
    pin = pinParam;
    algo = 'MD5';
  }

  const info: OtpInfoModel = {
    secretB32: secretClean,
    secret: secretBytes,
    algo,
    digits,
    period,
    counter,
    pin,
  };
  const entry: VaultEntryModel = {
    type,
    uuid: uuidV4(rand),
    name: account,
    issuer,
    note: '',
    favorite: false,
    icon: null,
    iconMime: null,
    iconHash: null,
    info,
    groups: [],
  };
  return entry;
}
