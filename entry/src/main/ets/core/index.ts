// core 对外统一导出（不含任何 ArkUI / UIAbility 依赖，纯逻辑 + 注入式 crypto）。

// encoding
export { base32Decode, base32Encode, EncodingError } from './encoding/base32';
export { hexDecode, hexEncode } from './encoding/hex';
export { b64Decode, b64Encode } from './encoding/base64';

// model
export * from './model/types';

// crypto
export { CryptoPrimitives, CryptResult, CryptoError } from './crypto/primitives';
export { SymKey } from './crypto/keys';
export { HashAlg } from './crypto/hmac';
export {
  deriveMasterKey, decryptVaultFile, importVault, encryptVault,
  encryptVaultWithKey, changePasswordSlot,
  plaintextVaultFile, toBytesOld, paramsToJson, slotToJson, AuthError,
} from './crypto/vault';

// otp
export { generateOtp, advanceHotpCounter, OtpError, OtpCode, toHashAlg } from './otp/index';
export { hotp, hotpBinary, formatDecimal } from './otp/hotp';
export { totp } from './otp/totp';
export { steam } from './otp/steam';
export { motp } from './otp/motp';
export { yandex, yandexParseSecret, yandexValidateSecret, YandexError } from './otp/yandex';

// backup
export {
  parseVaultFile, parseContent, slotFromJson, entryFromJson, otpInfoFromJson,
  isEncryptedFile, VaultError, MAX_ENTRIES, MAX_ICON_BYTES,
} from './backup/parse';
export {
  contentToJson, entryToJson, infoToJson, groupToJson,
  exportableSlots, vaultFileToJsonText,
} from './backup/serialize';
export { JsonObject, ParseError } from './backup/jsonutil';

// util
export { uuidV4, isValidUuid, RandomSource } from './util/uuid';
export { utf8Encode, utf8Decode, concatBytes, u64BE, pow10Int, int32, nowEpochSeconds } from './util/bytes';
