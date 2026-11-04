// otpauth-migration:// 解析（Google Authenticator 导出二维码）。
// 链接形如：otpauth-migration://offline?data=<URL-encoded Base64(protobuf)>
// protobuf 结构（GA 官方 MigrationPayload）：
//   message OtpParameters { bytes secret=1; string name=2; string issuer=3;
//     Algorithm algorithm=4; DigitCount digits=5; OtpType type=6; int64 counter=7; }
//   message MigrationPayload { repeated OtpParameters otp_parameters=1; int32 version=2;
//     int32 batch_size=3; int32 batch_index=4; int32 batch_id=5; }

import {
  Algo, OtpInfoModel, OtpType, VaultEntryModel,
  b64Decode, base32Encode, utf8Decode, uuidV4, RandomSource,
} from '../index';

export class MigrationError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'MigrationError';
  }
}

const WIRE_VARINT = 0;
const WIRE_64BIT = 1;
const WIRE_LEN = 2;
const WIRE_32BIT = 5;

/** 极简 protobuf 读取器（仅覆盖 migration payload 用到的类型） */
class ProtoReader {
  private buf: Uint8Array;
  private pos: number = 0;

  constructor(buf: Uint8Array) {
    this.buf = buf;
  }

  eof(): boolean {
    return this.pos >= this.buf.length;
  }

  varint(): number {
    let result = 0;
    let shift = 0;
    while (this.pos < this.buf.length) {
      const b = this.buf[this.pos];
      this.pos += 1;
      result += (b & 0x7f) * Math.pow(2, shift);
      shift += 7;
      if ((b & 0x80) === 0) {
        return result;
      }
      if (shift > 63) {
        throw new MigrationError('varint 过长');
      }
    }
    throw new MigrationError('varint 截断');
  }

  tag(): number {
    return this.varint();
  }

  lenDelimited(): Uint8Array {
    const len = this.varint();
    if (len < 0 || this.pos + len > this.buf.length) {
      throw new MigrationError('长度前缀越界');
    }
    const out = this.buf.subarray(this.pos, this.pos + len);
    this.pos += len;
    return out;
  }

  skip(wireType: number): void {
    if (wireType === WIRE_VARINT) {
      this.varint();
    } else if (wireType === WIRE_LEN) {
      this.lenDelimited();
    } else if (wireType === WIRE_64BIT) {
      this.pos += 8;
    } else if (wireType === WIRE_32BIT) {
      this.pos += 4;
    } else {
      throw new MigrationError(`不支持的 wire type: ${wireType}`);
    }
    if (this.pos > this.buf.length) {
      throw new MigrationError('字段越界');
    }
  }

  bytesField(): Uint8Array {
    return this.lenDelimited();
  }

  stringField(): string {
    return utf8Decode(this.lenDelimited());
  }
}

interface MigrationOtp {
  secret: Uint8Array;
  name: string;
  issuer: string;
  algo: number;
  digits: number;
  type: number;
  counter: number;
}

function parseOtpParameters(buf: Uint8Array): MigrationOtp {
  const r = new ProtoReader(buf);
  const o: MigrationOtp = {
    secret: new Uint8Array(0),
    name: '',
    issuer: '',
    algo: 0,
    digits: 0,
    type: 0,
    counter: 0,
  };
  while (!r.eof()) {
    const tag = r.tag();
    const field = Math.floor(tag / 8);
    const wire = tag & 7;
    if (field === 1 && wire === WIRE_LEN) {
      o.secret = r.bytesField();
    } else if (field === 2 && wire === WIRE_LEN) {
      o.name = r.stringField();
    } else if (field === 3 && wire === WIRE_LEN) {
      o.issuer = r.stringField();
    } else if (field === 4 && wire === WIRE_VARINT) {
      o.algo = r.varint();
    } else if (field === 5 && wire === WIRE_VARINT) {
      o.digits = r.varint();
    } else if (field === 6 && wire === WIRE_VARINT) {
      o.type = r.varint();
    } else if (field === 7 && wire === WIRE_VARINT) {
      o.counter = r.varint();
    } else {
      r.skip(wire);
    }
  }
  return o;
}

function toAlgo(v: number): Algo {
  switch (v) {
    case 2:
      return 'SHA256';
    case 3:
      return 'SHA512';
    case 4:
      return 'MD5';
    default:
      return 'SHA1';
  }
}

function toDigits(v: number): number {
  return v === 2 ? 8 : 6;
}

function toType(v: number): OtpType {
  return v === 1 ? 'hotp' : 'totp';
}

/** 从链接中取出 data 参数并解码为 protobuf 字节 */
function decodePayload(uri: string): Uint8Array {
  const q = uri.indexOf('?');
  if (q < 0) {
    throw new MigrationError('迁移链接缺少 data 参数');
  }
  const query = uri.substring(q + 1);
  let raw = '';
  for (const kv of query.split('&')) {
    const eq = kv.indexOf('=');
    if (eq > 0 && kv.substring(0, eq) === 'data') {
      raw = kv.substring(eq + 1);
      break;
    }
  }
  if (raw.length === 0) {
    throw new MigrationError('迁移链接缺少 data 参数');
  }
  let text = raw;
  try {
    text = decodeURIComponent(raw);
  } catch (e) {
    throw new MigrationError('data 参数 URL 编码非法');
  }
  // 兼容 URL-safe Base64 与缺失 padding
  text = text.split('-').join('+').split('_').join('/').replace(/\s/g, '');
  while (text.length % 4 !== 0) {
    text += '=';
  }
  try {
    return b64Decode(text);
  } catch (e) {
    throw new MigrationError('data 不是合法 Base64');
  }
}

/**
 * 解析 otpauth-migration:// 链接，返回条目数组（一次可含多条）。
 * 分批导出（batch_size>1）时每次扫码只含本批条目，由调用方提示用户继续扫描。
 */
export interface MigrationResult {
  entries: VaultEntryModel[];
  /** 分批导出时的进度提示（如「第 2/3 批」），单批为空串 */
  batch: string;
}

export function parseMigrationUri(uri: string, rand: RandomSource): MigrationResult {
  const payload = decodePayload(uri);
  const r = new ProtoReader(payload);
  const out: VaultEntryModel[] = [];
  let batchSize = 0;
  let batchIndex = 0;
  while (!r.eof()) {
    const tag = r.tag();
    const field = Math.floor(tag / 8);
    const wire = tag & 7;
    if (field === 1 && wire === WIRE_LEN) {
      const raw = r.bytesField();
      const p = parseOtpParameters(raw);
      if (p.secret.length === 0) {
        continue;
      }
      const type = toType(p.type);
      const info: OtpInfoModel = {
        secretB32: base32Encode(p.secret),
        secret: p.secret,
        algo: toAlgo(p.algo),
        digits: toDigits(p.digits),
        period: 30,
        counter: type === 'hotp' ? p.counter : 0,
        pin: '',
      };
      const e: VaultEntryModel = {
        type: type,
        uuid: uuidV4(rand),
        name: p.name,
        issuer: p.issuer,
        note: '',
        favorite: false,
        icon: null,
        iconMime: null,
        iconHash: null,
        info: info,
        groups: [],
      };
      out.push(e);
    } else if (field === 3 && wire === WIRE_VARINT) {
      batchSize = r.varint();
    } else if (field === 4 && wire === WIRE_VARINT) {
      batchIndex = r.varint();
    } else {
      r.skip(wire);
    }
  }
  if (out.length === 0) {
    throw new MigrationError('迁移数据中没有任何可用条目');
  }
  const batch = batchSize > 1 ? `第 ${batchIndex + 1}/${batchSize} 批` : '';
  return { entries: out, batch: batch };
}

/** 判断链接是否为 Google Authenticator 迁移链接 */
export function isMigrationUri(uri: string): boolean {
  return uri.startsWith('otpauth-migration://');
}
