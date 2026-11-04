// 密码学原语接口：core 逻辑只依赖此接口。
// - 设备实现：crypto/framework.ts（@kit.CryptoArchitectureKit，scrypt 走 TaskPool 由调用方约束）
// - 测试实现：Node/DevEco 单测注入 node:crypto 或纯 TS 实现，用于逐位复现 golden 向量。
// 设计动机：ArkTS cryptoFramework 全异步且不可脱离设备运行，接口化让纯逻辑现在即可验证。

import { SymKey } from './keys';
import { HashAlg } from './hmac';

export class CryptoError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'CryptoError';
  }
}

export interface CryptResult {
  data: Uint8Array; // 密文（不含 tag）
  tag: Uint8Array;  // 16 字节 GCM tag
  iv: Uint8Array;   // 使用的 12 字节 nonce（方便调用方记录）
}

export interface CryptoPrimitives {
  hmac(alg: HashAlg, key: SymKey, msg: Uint8Array): Promise<Uint8Array>;
  md5(data: Uint8Array): Promise<Uint8Array>;
  sha256(data: Uint8Array): Promise<Uint8Array>;
  // 密码字节已由调用方按 UTF-8 / 旧编码规则准备（见 crypto.ts 的 fallback）
  scrypt(password: Uint8Array, salt: Uint8Array, n: number, r: number, p: number, dkLen: number): Promise<Uint8Array>;
  aesGcmEncrypt(key: SymKey, iv: Uint8Array, plaintext: Uint8Array): Promise<CryptResult>;
  // 注意：Aegis 分开存 tag；实现内部需按平台习惯 ct||tag 拼接后 doFinal
  aesGcmDecrypt(key: SymKey, iv: Uint8Array, ciphertext: Uint8Array, tag: Uint8Array): Promise<Uint8Array>;
  generateAesKey(): SymKey;          // 随机 32 字节 AES-256 key
  generateRandomBytes(len: number): Uint8Array;
  // 生物识别槽（HUKS 包裹 masterKey，对齐 Android BiometricSlot）在 M4 设计后扩展，
  // 参见 docs/M1_CORE_DESIGN.md §8；M1 导入路径只处理 Raw/Password 槽。
}
