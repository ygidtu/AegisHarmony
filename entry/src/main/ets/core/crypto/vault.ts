// Vault 加解密编排（平台无关，依赖 CryptoPrimitives 接口）。
// 严格对齐 Android：
//   crypto/CryptoUtils.java（toBytes / toBytesOld 尾随零 bug）
//   ui/tasks/PasswordSlotDecryptTask.java（遍历槽 + 旧编码 fallback + repaired）
//   vault/VaultFile.java + VaultFileCredentials（getContent(creds)/加密）
//
// 关键兼容点（COMPATIBILITY.md §6）：
//   - masterKey 32 字节；AES-256-GCM；nonce 12；tag 16；无 AAD
//   - Aegis 的 db 与 slot.key 均为“纯密文”，tag 单独存 params.tag（不截末 16 字节）
//   - 遍历所有 type=1 密码槽（含 is_backup=true）
//   - repaired=false 且旧编码字节 >64 时，UTF-8 直解失败后回退 toBytesOld

import { CryptoPrimitives, CryptResult } from './primitives';
import { SymKey } from './keys';
import {
  VaultFileModel, VaultContentModel, SlotModel, VaultHeaderModel, CryptParamsModel,
  SLOT_TYPE_PASSWORD,
} from '../model/types';
import { hexDecode, hexEncode } from '../encoding/hex';
import { b64Decode, b64Encode } from '../encoding/base64';
import { utf8Encode, utf8Decode, concatBytes } from '../util/bytes';
import { parseVaultFile, isEncryptedFile, parseContent, cryptParamsFromJson } from '../backup/parse';
import { JsonObject } from '../backup/jsonutil';
import { RandomSource, uuidV4 } from '../util/uuid';
import { VaultError } from '../backup/parse';

export class AuthError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'AuthError';
  }
}

export interface DecryptOutcome {
  content: VaultContentModel;
  slot: SlotModel | null;      // 成功解锁所用槽
  repaired: boolean;           // 是否需要把该槽标记 repaired=true 再导出
}

/**
 * 复刻 CryptoUtils.toBytesOld(char[])：
 * Java UTF-8.encode 分配 capacity=3*len，array() 返回整个 backing array，
 * 即“真实 UTF-8 字节 + 补零到 3*len”。
 */
export function toBytesOld(password: string): Uint8Array {
  const real = utf8Encode(password);
  const capacity = 3 * password.length; // UTF-16 码元数
  if (real.length >= capacity) {
    return real;
  }
  const out = new Uint8Array(capacity);
  out.set(real, 0); // 其余为 0
  return out;
}

/** 遍历密码槽，尝试用密码解出 32 字节 masterKey。含旧编码 fallback。 */
export async function deriveMasterKey(
  prims: CryptoPrimitives, slots: SlotModel[], password: string
): Promise<{ masterKey: Uint8Array; slot: SlotModel; repaired: boolean }> {
  const pwNew = utf8Encode(password);
  const pwOld = toBytesOld(password);

  for (const slot of slots) {
    if (slot.type !== SLOT_TYPE_PASSWORD) {
      continue;
    }
    let derived: Uint8Array;
    try {
      derived = await prims.scrypt(pwNew, hexDecode(slot.salt), slot.n, slot.r, slot.p, 32);
    } catch (e) {
      continue; // 参数非法等，试下一个槽
    }
    const key = new SymKey('AES', derived);
    try {
      const mk = await prims.aesGcmDecrypt(
        key, hexDecode(slot.keyParams.nonce), hexDecode(slot.key), hexDecode(slot.keyParams.tag)
      );
      if (mk.length !== 32) {
        continue;
      }
      // 成功：若 repaired=false，Android 会用“新编码 key”重加密修复
      const repaired = !slot.repaired;
      return { masterKey: mk, slot, repaired };
    } catch (e) {
      // 旧编码 fallback（对齐 PasswordSlotDecryptTask）
      if (slot.repaired || pwOld.length <= 64) {
        continue;
      }
      let oldDerived: Uint8Array;
      try {
        oldDerived = await prims.scrypt(pwOld, hexDecode(slot.salt), slot.n, slot.r, slot.p, 32);
      } catch (e2) {
        continue;
      }
      const oldKey = new SymKey('AES', oldDerived);
      try {
        const mk = await prims.aesGcmDecrypt(
          oldKey, hexDecode(slot.keyParams.nonce), hexDecode(slot.key), hexDecode(slot.keyParams.tag)
        );
        if (mk.length === 32) {
          // Android 修复时用“新编码 key”重写槽
          return { masterKey: mk, slot, repaired: true };
        }
      } catch (e3) {
        continue;
      }
    }
  }
  throw new AuthError('NO_USABLE_PASSWORD_SLOT');
}

/** 解密已解析的 VaultFile（加密）-> content 模型 */
export async function decryptVaultFile(
  prims: CryptoPrimitives, file: VaultFileModel, password: string, rand: RandomSource
): Promise<DecryptOutcome> {
  if (!isEncryptedFile(file)) {
    const { content } = parseContent(file.dbPlain as JsonObject, rand);
    return { content, slot: null, repaired: false };
  }
  const slots = file.header.slots as SlotModel[];
  const { masterKey, slot, repaired } = await deriveMasterKey(prims, slots, password);
  const key = new SymKey('AES', masterKey);
  const dbBytes = b64Decode(file.dbB64 as string);
  const params = file.header.params as CryptParamsModel;
  let plain: Uint8Array;
  try {
    plain = await prims.aesGcmDecrypt(key, hexDecode(params.nonce), dbBytes, hexDecode(params.tag));
  } catch (e) {
    throw new VaultError('failed to decrypt vault');
  }
  const contentObj = JSON.parse(utf8Decode(plain)) as JsonObject;
  const { content } = parseContent(contentObj, rand);
  return { content, slot, repaired };
}

/** 一站式：从原始 JSON 文本 + 密码导入（明文时忽略密码） */
export async function importVault(
  prims: CryptoPrimitives, raw: string, password: string, rand: RandomSource
): Promise<DecryptOutcome> {
  const file = parseVaultFile(raw, rand);
  return decryptVaultFile(prims, file, password, rand);
}

/** 用密码槽加密 content，生成可被 Android 导入的 VaultFile 文本（新建/重加密路径）。 */
export async function encryptVault(
  prims: CryptoPrimitives, contentObj: JsonObject, password: string, rand: RandomSource
): Promise<string> {
  const masterKey = prims.generateAesKey();
  const pw = utf8Encode(password);
  const salt = prims.generateRandomBytes(16);
  const derived = await prims.scrypt(pw, salt, 32768, 8, 1, 32); // 默认参数（新备份）
  const slotKey = new SymKey('AES', derived);
  const slotNonce = prims.generateRandomBytes(12);
  const slotEnc = await prims.aesGcmEncrypt(slotKey, slotNonce, masterKey.data);
  const slot: SlotModel = {
    type: SLOT_TYPE_PASSWORD,
    uuid: uuidV4(rand),
    key: hexEncode(slotEnc.data),
    keyParams: { nonce: hexEncode(slotNonce), tag: hexEncode(slotEnc.tag) },
    n: 32768, r: 8, p: 1, salt: hexEncode(salt), repaired: true, isBackup: false,
  };
  const dbNonce = prims.generateRandomBytes(12);
  const enc = await prims.aesGcmEncrypt(masterKey, dbNonce, utf8Encode(JSON.stringify(contentObj)));
  const file: VaultFileModel = {
    version: 1,
    header: { slots: [slot], params: { nonce: hexEncode(dbNonce), tag: hexEncode(enc.tag) } },
    dbB64: b64Encode(enc.data),
    dbPlain: null,
  };
  return vaultFileToJson(file);
}

/** 用已有槽 + masterKey 重加密 db（条目编辑/删除后保存；槽本身不变，nonce 全新）。 */
export async function encryptVaultWithKey(
  prims: CryptoPrimitives, slots: SlotModel[], masterKey: Uint8Array, contentObj: JsonObject
): Promise<string> {
  const dbNonce = prims.generateRandomBytes(12);
  const enc = await prims.aesGcmEncrypt(new SymKey('AES', masterKey), dbNonce, utf8Encode(JSON.stringify(contentObj)));
  const file: VaultFileModel = {
    version: 1,
    header: { slots: slots, params: { nonce: hexEncode(dbNonce), tag: hexEncode(enc.tag) } },
    dbB64: b64Encode(enc.data),
    dbPlain: null,
  };
  return vaultFileToJson(file);
}

/** 修改主密码：用新密码派生新槽包裹现有 masterKey（masterKey 不变，旧密码槽被替换）。 */
export async function changePasswordSlot(
  prims: CryptoPrimitives, masterKey: Uint8Array, newPassword: string, rand: RandomSource
): Promise<SlotModel> {
  const pw = utf8Encode(newPassword);
  const salt = prims.generateRandomBytes(16);
  const derived = await prims.scrypt(pw, salt, 32768, 8, 1, 32);
  const slotKey = new SymKey('AES', derived);
  const nonce = prims.generateRandomBytes(12);
  const enc = await prims.aesGcmEncrypt(slotKey, nonce, masterKey);
  const slot: SlotModel = {
    type: SLOT_TYPE_PASSWORD,
    uuid: uuidV4(rand),
    key: hexEncode(enc.data),
    keyParams: { nonce: hexEncode(nonce), tag: hexEncode(enc.tag) },
    n: 32768, r: 8, p: 1, salt: hexEncode(salt), repaired: true, isBackup: false,
  };
  return slot;
}

/** 明文 content -> VaultFile 文本 */
export function plaintextVaultFile(contentObj: JsonObject): string {
  const file: VaultFileModel = {
    version: 1,
    header: { slots: null, params: null },
    dbB64: null,
    dbPlain: contentObj,
  };
  return vaultFileToJson(file);
}

function vaultFileToJson(f: VaultFileModel): string {
  const headerObj: JsonObject = {};
  headerObj['slots'] = f.header.slots === null ? null : f.header.slots.map(slotToJson);
  headerObj['params'] = f.header.params === null ? null : paramsToJson(f.header.params);
  const obj: JsonObject = {};
  obj['version'] = f.version;
  obj['header'] = headerObj;
  obj['db'] = f.dbB64 === null ? (f.dbPlain as JsonObject) : f.dbB64;
  return JSON.stringify(obj);
}

export function paramsToJson(p: CryptParamsModel): JsonObject {
  const o: JsonObject = {};
  o['nonce'] = p.nonce;
  o['tag'] = p.tag;
  return o;
}

export function slotToJson(s: SlotModel): JsonObject {
  const o: JsonObject = {};
  o['type'] = s.type;
  o['uuid'] = s.uuid;
  o['key'] = s.key;
  o['key_params'] = paramsToJson(s.keyParams);
  if (s.type === SLOT_TYPE_PASSWORD) {
    o['n'] = s.n;
    o['r'] = s.r;
    o['p'] = s.p;
    o['salt'] = s.salt;
    o['repaired'] = s.repaired;
    o['is_backup'] = s.isBackup;
  }
  return o;
}
