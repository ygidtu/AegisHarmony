// 导出/序列化（对齐 Android Vault.toJson / VaultEntry.toJson / OtpInfo.toJson /
// VaultFileCredentials.exportable()）。
// 规则（COMPATIBILITY.md §9）：
//   - 顶层 version=1；content version=3；保留 entry/group UUID、数组顺序、groups 顺序
//   - 剥离 type=2 (biometric)；若存在 is_backup=true 槽则剥离普通密码槽
//   - motp/yandex 输出 pin；steam/totp 输出 period；hotp 输出 counter
//   - 不重编码图标；icon 为 null 时显式写 null

import {
  VaultContentModel, VaultEntryModel, VaultGroupModel, SlotModel, VaultFileModel,
  VAULT_CONTENT_VERSION, SLOT_TYPE_PASSWORD, SLOT_TYPE_BIOMETRIC,
} from '../model/types';
import { JsonObject } from './jsonutil';
import { paramsToJson, slotToJson } from '../crypto/vault';
import { base32Encode } from '../encoding/base32';

export function infoToJson(e: VaultEntryModel): JsonObject {
  const o: JsonObject = {};
  // 对齐 Android OtpInfo.toJson：从 secret 字节重新 Base32 编码（大写、无 padding）
  o['secret'] = base32Encode(e.info.secret);
  o['algo'] = e.info.algo;
  o['digits'] = e.info.digits;
  switch (e.type) {
    case 'totp':
    case 'steam':
      o['period'] = e.info.period;
      break;
    case 'hotp':
      o['counter'] = e.info.counter;
      break;
    case 'motp':
    case 'yandex':
      o['period'] = e.info.period;
      o['pin'] = e.info.pin;
      break;
    default:
      break;
  }
  return o;
}

export function entryToJson(e: VaultEntryModel): JsonObject {
  const o: JsonObject = {};
  o['type'] = e.type;
  o['uuid'] = e.uuid;
  o['name'] = e.name;
  o['issuer'] = e.issuer;
  o['note'] = e.note;
  o['favorite'] = e.favorite;
  o['icon'] = e.icon === null ? null : e.icon;
  if (e.icon !== null) {
    o['icon_mime'] = e.iconMime;
    o['icon_hash'] = e.iconHash;
  }
  o['info'] = infoToJson(e);
  o['groups'] = e.groups.slice();
  return o;
}

export function groupToJson(g: VaultGroupModel): JsonObject {
  const o: JsonObject = {};
  o['uuid'] = g.uuid;
  o['name'] = g.name;
  return o;
}

export function contentToJson(c: VaultContentModel): JsonObject {
  const o: JsonObject = {};
  o['version'] = VAULT_CONTENT_VERSION;
  const entries: Object[] = [];
  for (const e of c.entries) {
    entries.push(entryToJson(e));
  }
  o['entries'] = entries;
  const groups: Object[] = [];
  for (const g of c.groups) {
    groups.push(groupToJson(g));
  }
  o['groups'] = groups;
  o['icons_optimized'] = c.iconsOptimized;
  return o;
}

/**
 * 导出用 slot 列表：剥离 biometric；若存在备份密码槽则剥离普通密码槽（Raw 槽保留）。
 * 严格对齐 SlotList.exportable()。
 */
export function exportableSlots(slots: SlotModel[]): SlotModel[] {
  let hasBackupSlots = false;
  for (const s of slots) {
    if (s.type === SLOT_TYPE_PASSWORD && s.isBackup) {
      hasBackupSlots = true;
      break;
    }
  }
  const out: SlotModel[] = [];
  for (const s of slots) {
    if (s.type === SLOT_TYPE_BIOMETRIC) {
      continue;
    }
    if (hasBackupSlots && s.type === SLOT_TYPE_PASSWORD && !s.isBackup) {
      continue;
    }
    out.push(s);
  }
  return out;
}

export interface ExportFileParams {
  content: VaultContentModel;
  headerSlots: SlotModel[] | null;   // 明文传 null
  headerParams: { nonce: string; tag: string } | null;
  db: string | null;                 // 加密：Base64；明文：null
}

export function vaultFileToJsonText(p: ExportFileParams): string {
  const obj: JsonObject = {};
  obj['version'] = 1;
  const header: JsonObject = {};
  if (p.headerSlots === null) {
    header['slots'] = null;
  } else {
    header['slots'] = p.headerSlots.map(slotToJson);
  }
  header['params'] = p.headerParams === null ? null : paramsToJson(p.headerParams);
  obj['header'] = header;
  obj['db'] = p.db === null ? contentToJson(p.content) : p.db;
  return JSON.stringify(obj, null, 4);
}
