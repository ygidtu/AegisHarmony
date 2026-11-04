// 设备端 CryptoPrimitives 实现（HarmonyOS Crypto Architecture Kit，API 18+）。
//
// 注意：scrypt 会阻塞，调用方应在 TaskPool 中执行（见文件尾说明）。
// 真机验证要点（对齐 @ohos.security.cryptoFramework d.ts）：
//   - GCM 解密：authTag 放入 GcmParamsSpec（init 参数），doFinal 只传“纯密文”，
//     绝不能把 ct||tag 拼接后传入（那是 WebCrypto 语义，此处会导致验签必败）。
//   - GCM 加密：doFinal 输出 = 密文 + 末尾 16 字节 authTag，需拆分。
//   - ScryptSpec：passphrase 支持 Uint8Array（允许尾随零，兼容 toBytesOld fallback）。

import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BusinessError } from '@kit.BasicServicesKit';

import { CryptoPrimitives, CryptResult, CryptoError } from './primitives';
import { SymKey } from './keys';
import { HashAlg } from './hmac';

function toBlob(u8: Uint8Array): cryptoFramework.DataBlob {
  return { data: u8 };
}

function macAlgName(alg: HashAlg): string {
  // createMac 使用摘要算法名：'SHA1' | 'SHA256' | 'SHA512'
  return alg;
}

async function genHmacKey(data: Uint8Array): Promise<cryptoFramework.SymKey> {
  const kg = cryptoFramework.createSymKeyGenerator('HMAC');
  return kg.convertKeySync(toBlob(data));
}

async function genAesSymKey(data: Uint8Array): Promise<cryptoFramework.SymKey> {
  const kg = cryptoFramework.createSymKeyGenerator('AES256');
  return kg.convertKeySync(toBlob(data));
}

class FrameworkPrims implements CryptoPrimitives {
  async hmac(alg: HashAlg, key: SymKey, msg: Uint8Array): Promise<Uint8Array> {
    const mac = cryptoFramework.createMac(macAlgName(alg));
    const symKey = await genHmacKey(key.data);
    await mac.init(symKey);
    await mac.update(toBlob(msg));
    const out = await mac.doFinal();
    return out.data;
  }

  async md5(data: Uint8Array): Promise<Uint8Array> {
    const md = cryptoFramework.createMd('MD5');
    await md.update(toBlob(data));
    const out = await md.digest();
    return out.data;
  }

  async sha256(data: Uint8Array): Promise<Uint8Array> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update(toBlob(data));
    const out = await md.digest();
    return out.data;
  }

  async scrypt(password: Uint8Array, salt: Uint8Array, n: number, r: number, p: number, dkLen: number): Promise<Uint8Array> {
    // 调用方需在 TaskPool 内执行本方法（scrypt N=32768,r=8 约需 32 MiB）。
    const spec: cryptoFramework.ScryptSpec = {
      algName: 'SCRYPT',
      passphrase: password, // Uint8Array 允许尾随零 -> 支持 toBytesOld fallback
      salt,
      n, r, p,
      maxMemory: 64 * 1024 * 1024,
      keySize: dkLen,
    };
    const kdf = cryptoFramework.createKdf('SCRYPT');
    try {
      const out = await kdf.generateSecret(spec);
      return out.data;
    } catch (e) {
      const err = e as BusinessError;
      throw new CryptoError(`scrypt failed: ${err.code} ${err.message}`);
    }
  }

  async aesGcmEncrypt(key: SymKey, iv: Uint8Array, plaintext: Uint8Array): Promise<CryptResult> {
    const symKey = await genAesSymKey(key.data);
    const cipher = cryptoFramework.createCipher('AES256|GCM');
    const params: cryptoFramework.GcmParamsSpec = {
      iv: toBlob(iv),
      aad: toBlob(new Uint8Array(0)),
      authTag: toBlob(new Uint8Array(16)), // 加密方向：占位空 tag，真实 tag 从 doFinal 输出尾部取
      algName: 'GcmParamsSpec',
    };
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);
    // GCM：doFinal 返回末尾 16 字节为 authTag，其余为密文
    const out = await cipher.doFinal(toBlob(plaintext));
    const all = out.data;
    if (all.length < 16) {
      throw new CryptoError('gcm output too short');
    }
    const tag = all.slice(all.length - 16);
    const ct = all.slice(0, all.length - 16);
    return { data: ct, tag, iv };
  }

  async aesGcmDecrypt(key: SymKey, iv: Uint8Array, ciphertext: Uint8Array, tag: Uint8Array): Promise<Uint8Array> {
    const symKey = await genAesSymKey(key.data);
    const cipher = cryptoFramework.createCipher('AES256|GCM');
    // 解密方向：authTag 必须在 init 参数中给出（16 字节）
    const params: cryptoFramework.GcmParamsSpec = {
      iv: toBlob(iv),
      aad: toBlob(new Uint8Array(0)),
      authTag: toBlob(tag),
      algName: 'GcmParamsSpec',
    };
    await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, params);
    // doFinal 只传纯密文（Aegis 的 db / slot.key 均为不含 tag 的纯密文）
    try {
      const out = await cipher.doFinal(toBlob(ciphertext));
      return out.data;
    } catch (e) {
      const err = e as BusinessError;
      throw new CryptoError(`gcm decrypt failed (auth?): ${err.code}`);
    }
  }

  generateAesKey(): SymKey {
    const rand = cryptoFramework.createRandom();
    const blob = rand.generateRandomSync(32);
    if (!blob) {
      throw new CryptoError('random gen failed');
    }
    return new SymKey('AES', blob.data);
  }

  generateRandomBytes(len: number): Uint8Array {
    const rand = cryptoFramework.createRandom();
    const blob = rand.generateRandomSync(len);
    if (!blob) {
      throw new CryptoError('random gen failed');
    }
    return blob.data;
  }
}

let instance: FrameworkPrims | null = null;

export function frameworkPrimitives(): CryptoPrimitives {
  if (instance === null) {
    instance = new FrameworkPrims();
  }
  return instance;
}

// —— TaskPool 说明（scrypt）——
// 上层（EntryAbility / 导入服务）应这样调用解锁：
//   import { taskpool } from '@kit.ArkTS';
//   @Concurrent function deriveTask(password: string, salt: Uint8Array, n: number, r: number, p: number) { ... }
//   const masterKey = await taskpool.execute(deriveTask, ...);
// 由于 @Concurrent 函数不能捕获外部实例，实际做法是把 primitives 的 scrypt 单独包成并发任务。
// 见 docs/M1_CORE_DESIGN.md §4.1。UI 层当前在主线程等待（导入为一次性操作，可接受）。
