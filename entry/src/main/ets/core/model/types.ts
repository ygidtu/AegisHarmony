// 数据模型（对齐 Android vault/VaultEntry.java、otp/OtpInfo.java、vault/slots/*）。

export type OtpType = 'totp' | 'hotp' | 'steam' | 'motp' | 'yandex';
export type Algo = 'SHA1' | 'SHA256' | 'SHA512' | 'MD5';

/** info 解析后的规范形态。secret 同时保留原始 Base32（导出用）与解码字节（OTP 用）。 */
export interface OtpInfoModel {
  secretB32: string;
  secret: Uint8Array;
  algo: Algo;
  digits: number;
  period: number;   // totp/steam 使用；motp=10、yandex=30 固定
  counter: number;  // hotp
  pin: string;      // motp/yandex；其它为空
}

export interface VaultEntryModel {
  type: OtpType;
  uuid: string;
  name: string;
  issuer: string;
  note: string;
  favorite: boolean;
  icon: string | null;           // Base64 原始字节，不重新编码（契约 §11-7）
  iconMime: string | null;       // image/png | image/jpeg | image/svg+xml
  iconHash: string | null;       // hex 小写；缺失时按 SHA256(mime‖bytes) 重算
  info: OtpInfoModel;
  groups: string[];              // 分组 UUID，插入序
}

export interface VaultGroupModel {
  uuid: string;
  name: string;
}

export interface VaultContentModel {
  version: number;               // 迁移后统一按 3 语义处理；原始版本见 sourceVersion
  sourceVersion: number;
  entries: VaultEntryModel[];    // 数组顺序 = 自定义排序，禁止重排
  groups: VaultGroupModel[];
  iconsOptimized: boolean;
  groupsMigrationFresh: boolean;
}

// header/slots（对齐 Slot.java）
export const SLOT_TYPE_RAW = 0;
export const SLOT_TYPE_PASSWORD = 1;
export const SLOT_TYPE_BIOMETRIC = 2;

export interface CryptParamsModel {
  nonce: string; // hex
  tag: string;   // hex
}

export interface SlotModel {
  type: number;
  uuid: string;
  key: string;             // hex（加密的 masterKey 或 keystore 包裹数据）
  keyParams: CryptParamsModel;
  // PasswordSlot 独有
  n: number;
  r: number;
  p: number;
  salt: string;            // hex
  repaired: boolean;
  isBackup: boolean;
}

export interface VaultHeaderModel {
  slots: SlotModel[] | null;
  params: CryptParamsModel | null;
}

export interface VaultFileModel {
  version: number;
  header: VaultHeaderModel;
  dbB64: string | null;      // 加密时 Base64 密文
  dbPlain: Record<string, Object | null> | null; // 明文时 content JSON
}

export const VAULT_FILE_VERSION = 1;
export const VAULT_CONTENT_VERSION = 3;
export const HOTP_DEFAULT_COUNTER = 0;
export const TOTP_DEFAULT_PERIOD = 30;
export const MOTP_PERIOD = 10;
export const MOTP_DIGITS = 6;
export const YANDEX_DIGITS = 8;

export function entryAccountId(e: VaultEntryModel): string {
  // 账户标识 = issuer + name（契约 §8.2）；展示用途
  return e.issuer.length > 0 ? `${e.issuer}: ${e.name}` : e.name;
}
