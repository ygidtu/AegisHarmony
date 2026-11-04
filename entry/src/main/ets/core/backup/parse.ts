// 备份解析：VaultFile 判定（明文/加密）、slots 解析、content 解析 + v1/v2 迁移、entry/info 解析。
// 严格对齐 Android：
//   VaultFile.fromJson / Slot.fromJson / Vault.fromJson / VaultEntry.fromJson / OtpInfo.fromJson
//   Vault.migrateOldGroup
// 兼容行为（COMPATIBILITY.md §4.1）：
//   - 非 motp 条目 algo=MD5 -> 强制 SHA1
//   - digits 1..10；period>0；counter>=0
//   - uuid 缺失 -> 生成新 UUID v4
//   - groups 引用不存在的分组 -> 从条目移除
//   - 图标解析错误 -> 忽略图标但保留条目
//   - content version > 3 拒绝；顶层 version > 1 拒绝
// DoS 上限（§11-11）：条目数、图标字节数、scrypt 参数。

import {
  VaultFileModel, VaultHeaderModel, SlotModel, CryptParamsModel,
  VaultContentModel, VaultEntryModel, VaultGroupModel, OtpInfoModel, OtpType, Algo,
  VAULT_FILE_VERSION, VAULT_CONTENT_VERSION, TOTP_DEFAULT_PERIOD, HOTP_DEFAULT_COUNTER,
  MOTP_PERIOD, MOTP_DIGITS, YANDEX_DIGITS,
  SLOT_TYPE_RAW, SLOT_TYPE_PASSWORD, SLOT_TYPE_BIOMETRIC,
} from '../model/types';
import { JsonObject, ParseError, asObject, objGet, objHas, getStr, optStr, getInt, optInt, getBool, optBool, getArr, parseJson } from './jsonutil';
import { base32Decode } from '../encoding/base32';
import { b64Decode } from '../encoding/base64';
import { hexDecode } from '../encoding/hex';
import { uuidV4 } from '../util/uuid';
import { RandomSource } from '../util/uuid';

export class VaultError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'VaultError';
  }
}

// —— DoS 上限（可按需调整）——
export const MAX_ENTRIES = 10000;
export const MAX_ICON_BYTES = 512 * 1024; // 512 KiB
export const MAX_JSON_BYTES = 32 * 1024 * 1024; // 32 MiB
export const SCRYPT_N_MAX = 1 << 20;    // 1048576
export const SCRYPT_R_MAX = 16;
export const SCRYPT_P_MAX = 64;

function checkAlgo(s: string): Algo {
  if (s === 'SHA1' || s === 'SHA256' || s === 'SHA512' || s === 'MD5') {
    return s;
  }
  throw new ParseError(`unsupported algo: ${s}`);
}

function checkType(s: string): OtpType {
  if (s === 'totp' || s === 'hotp' || s === 'steam' || s === 'motp' || s === 'yandex') {
    return s;
  }
  throw new ParseError(`unsupported otp type: ${s}`);
}

function checkDigits(d: number): number {
  if (d <= 0 || d > 10) {
    throw new ParseError(`unsupported amount of digits: ${d}`);
  }
  return d;
}

function checkPeriod(p: number): number {
  // 契约 §4.1-3：period > 0 且 <= Integer.MAX_VALUE/1000
  if (p <= 0 || p > 2147483) {
    throw new ParseError(`invalid period: ${p}`);
  }
  return p;
}

function checkScryptParams(n: number, r: number, p: number): void {
  if (n < 2 || (n & (n - 1)) !== 0 || n > SCRYPT_N_MAX) {
    throw new VaultError(`unsafe scrypt n: ${n}`);
  }
  if (r < 1 || r > SCRYPT_R_MAX) {
    throw new VaultError(`unsafe scrypt r: ${r}`);
  }
  if (p < 1 || p > SCRYPT_P_MAX) {
    throw new VaultError(`unsafe scrypt p: ${p}`);
  }
}

export function cryptParamsFromJson(obj: JsonObject): CryptParamsModel {
  return { nonce: getStr(obj, 'nonce'), tag: getStr(obj, 'tag') };
}

export function slotFromJson(obj: JsonObject, rand: RandomSource): SlotModel {
  let uuid: string;
  if (!objHas(obj, 'uuid')) {
    uuid = uuidV4(rand);
  } else {
    uuid = getStr(obj, 'uuid');
  }
  const type = getInt(obj, 'type');
  const slot: SlotModel = {
    type,
    uuid,
    key: getStr(obj, 'key'),
    keyParams: cryptParamsFromJson(asObject(getObjRequired(obj, 'key_params'))),
    n: 0, r: 0, p: 0, salt: '', repaired: false, isBackup: false,
  };
  if (type === SLOT_TYPE_PASSWORD) {
    slot.n = getInt(obj, 'n');
    slot.r = getInt(obj, 'r');
    slot.p = getInt(obj, 'p');
    slot.salt = getStr(obj, 'salt');
    slot.repaired = optBool(obj, 'repaired', false);
    slot.isBackup = optBool(obj, 'is_backup', false);
    checkScryptParams(slot.n, slot.r, slot.p);
    hexDecode(slot.salt);
    hexDecode(slot.key);
    hexDecode(slot.keyParams.nonce);
    hexDecode(slot.keyParams.tag);
  } else if (type !== SLOT_TYPE_RAW && type !== SLOT_TYPE_BIOMETRIC) {
    throw new VaultError('unrecognized slot type');
  }
  return slot;
}

function getObjRequired(obj: JsonObject, key: string): Object {
  const v = objGet(obj, key);
  if (v === undefined || v === null) {
    throw new ParseError(`missing object field: ${key}`);
  }
  return v;
}

/** 顶层 VaultFile 解析（对齐 VaultFile.fromJson；db 内容此时不解密） */
export function parseVaultFile(raw: string, rand: RandomSource): VaultFileModel {
  if (raw.length > MAX_JSON_BYTES) {
    throw new VaultError('backup too large');
  }
  const obj = parseJson(raw);
  const version = getInt(obj, 'version');
  if (version > VAULT_FILE_VERSION) {
    throw new VaultError('unsupported version');
  }
  const headerObj = asObject(getObjRequired(obj, 'header'));
  let slots: SlotModel[] | null = null;
  const slotsV = objGet(headerObj, 'slots');
  if (slotsV !== undefined && slotsV !== null) {
    slots = [];
    for (const s of slotsV as Object[]) {
      slots.push(slotFromJson(asObject(s), rand));
    }
  }
  let params: CryptParamsModel | null = null;
  const paramsV = objGet(headerObj, 'params');
  if (paramsV !== undefined && paramsV !== null) {
    params = cryptParamsFromJson(asObject(paramsV));
  }
  const db = getObjRequired(obj, 'db');
  const file: VaultFileModel = {
    version,
    header: { slots, params },
    dbB64: null,
    dbPlain: null,
  };
  if (slots === null && params === null) {
    file.dbPlain = asObject(db); // 明文
  } else {
    if (typeof db !== 'string') {
      throw new VaultError('encrypted vault db must be a string');
    }
    file.dbB64 = db as string;
  }
  return file;
}

export function isEncryptedFile(f: VaultFileModel): boolean {
  return f.dbB64 !== null;
}

/** info 解析（对齐 OtpInfo.fromJson，含 MD5 修正与类型固定值） */
export function otpInfoFromJson(type: OtpType, obj: JsonObject): OtpInfoModel {
  const secretB32 = getStr(obj, 'secret');
  const secret = base32Decode(secretB32);
  let algo = checkAlgo(getStr(obj, 'algo'));
  const digits = checkDigits(getInt(obj, 'digits'));

  // 历史 bug 兼容：非 motp 条目的 MD5 -> SHA1（契约 §4.1-1）
  if (type !== 'motp' && algo === 'MD5') {
    algo = 'SHA1';
  }

  const info: OtpInfoModel = {
    secretB32: secretB32.toUpperCase().replace(/=+$/, ''),
    secret,
    algo,
    digits,
    period: TOTP_DEFAULT_PERIOD,
    counter: HOTP_DEFAULT_COUNTER,
    pin: '',
  };
  switch (type) {
    case 'totp':
    case 'steam':
      info.period = checkPeriod(getInt(obj, 'period'));
      break;
    case 'hotp': {
      const c = getObjRequired(obj, 'counter');
      if (typeof c !== 'number' || c < 0) {
        throw new ParseError('invalid counter');
      }
      info.counter = c;
      break;
    }
    case 'motp':
      info.period = MOTP_PERIOD;
      info.digits = MOTP_DIGITS;
      info.algo = 'MD5';
      info.pin = getStr(obj, 'pin');
      break;
    case 'yandex':
      info.period = TOTP_DEFAULT_PERIOD;
      info.digits = YANDEX_DIGITS;
      info.algo = 'SHA256';
      info.pin = getStr(obj, 'pin');
      // Yandex secret 语义长度校验在生成时（yandex.ts）执行，这里只校验字节可解码
      break;
    default:
      throw new ParseError(`unsupported otp type: ${type}`);
  }
  return info;
}

/** 单条 entry 解析。failed-entry 语义由调用方处理（Android 整体抛；鸿蒙按契约继续） */
export function entryFromJson(obj: JsonObject, rand: RandomSource): VaultEntryModel {
  const uuid = objHas(obj, 'uuid') ? getStr(obj, 'uuid') : uuidV4(rand);
  const type = checkType(getStr(obj, 'type'));
  const info = otpInfoFromJson(type, asObject(getObjRequired(obj, 'info')));
  const entry: VaultEntryModel = {
    type,
    uuid,
    name: getStr(obj, 'name'),
    issuer: getStr(obj, 'issuer'),
    note: optStr(obj, 'note', ''),
    favorite: optBool(obj, 'favorite', false),
    icon: null,
    iconMime: null,
    iconHash: null,
    info,
    groups: [],
  };

  // 分组：有 groups 则忽略旧 group 字段（对齐 VaultEntry.fromJson）
  const oldGroup: string | null = objHas(obj, 'groups') ? null : optStr(obj, 'group', '');
  if (objHas(obj, 'groups')) {
    for (const g of getArr(obj, 'groups')) {
      if (typeof g === 'string') {
        entry.groups.push(g);
      }
    }
  }

  // 图标：解析错误静默忽略（对齐 Android），但保留条目
  const iconV = objGet(obj, 'icon');
  if (iconV !== undefined && iconV !== null) {
    try {
      if (typeof iconV !== 'string') {
        throw new ParseError('icon must be base64 string');
      }
      const bytes = b64Decode(iconV as string);
      if (bytes.length > MAX_ICON_BYTES) {
        throw new ParseError('icon too large');
      }
      const mime = optStr(obj, 'icon_mime', '');
      if (mime !== '' && mime !== 'image/png' && mime !== 'image/jpeg' && mime !== 'image/svg+xml') {
        // 未知 MIME：忽略图标（契约 §7）
        entry.icon = null;
      } else {
        entry.icon = iconV as string;
        entry.iconMime = mime === '' ? null : mime;
        entry.iconHash = objHas(obj, 'icon_hash') ? getStr(obj, 'icon_hash') : null;
      }
    } catch (e) {
      entry.icon = null;
      entry.iconMime = null;
      entry.iconHash = null;
    }
  }

  // 旧 group 字段暂存于 groups[0] 的 sentinel：用 `_` 前缀不可靠 -> 单独字段
  if (oldGroup !== null && oldGroup !== '') {
    entry.groups.push(OLD_GROUP_SENTINEL + oldGroup);
  }
  return entry;
}

export const OLD_GROUP_SENTINEL = '\u0000group:'; // 仅迁移期内部使用，导出不会出现

/** content 解析 + 迁移（对齐 Vault.fromJson + migrateOldGroup） */
export function parseContent(
  contentObj: JsonObject, rand: RandomSource
): { content: VaultContentModel; groupsMigrationFresh: boolean } {
  const ver = getInt(contentObj, 'version');
  if (ver > VAULT_CONTENT_VERSION) {
    throw new VaultError('Unsupported version');
  }
  const groups: VaultGroupModel[] = [];
  const seenGroups: Record<string, boolean> = {};
  if (objHas(contentObj, 'groups')) {
    for (const g of getArr(contentObj, 'groups')) {
      const go = asObject(g);
      const guuid = objHas(go, 'uuid') ? getStr(go, 'uuid') : uuidV4(rand);
      const gname = getStr(go, 'name');
      if (!seenGroups[guuid]) {
        seenGroups[guuid] = true;
        groups.push({ uuid: guuid, name: gname });
      }
    }
  }

  const entries: VaultEntryModel[] = [];
  let migrationFresh = false;
  for (const e of getArr(contentObj, 'entries')) {
    if (entries.length >= MAX_ENTRIES) {
      throw new VaultError('too many entries');
    }
    const entry = entryFromJson(asObject(e), rand);

    // 旧 group 迁移（对齐 Vault.migrateOldGroup）
    for (let gi = 0; gi < entry.groups.length; gi++) {
      const g = entry.groups[gi];
      if (g.startsWith(OLD_GROUP_SENTINEL)) {
        const name = g.substring(OLD_GROUP_SENTINEL.length);
        let found: VaultGroupModel | null = null;
        for (const gr of groups) {
          if (gr.name === name) {
            found = gr;
            break;
          }
        }
        if (found === null) {
          found = { uuid: uuidV4(rand), name };
          groups.push(found);
        }
        entry.groups.splice(gi, 1);
        entry.groups.push(found.uuid);
        migrationFresh = true;
        break;
      }
    }

    // 引用不存在的分组 -> 移除（对齐 Vault.fromJson）
    const pruned: string[] = [];
    for (const guuid of entry.groups) {
      if (seenGroups[guuid] || groups.findIndex((x) => x.uuid === guuid) >= 0) {
        pruned.push(guuid);
        seenGroups[guuid] = true;
      }
    }
    entry.groups = pruned;

    entries.push(entry);
  }

  // 对齐 Android Vault.fromJson：`if (!obj.optBoolean("icons_optimized")) set false`
  // 即仅当字段存在且为 true 时才为 true。
  const iconsOptimized = objHas(contentObj, 'icons_optimized') && getBool(contentObj, 'icons_optimized') === true;

  return {
    content: {
      version: VAULT_CONTENT_VERSION,
      sourceVersion: ver,
      entries,
      groups,
      iconsOptimized,
      groupsMigrationFresh: migrationFresh,
    },
    groupsMigrationFresh: migrationFresh,
  };
}
