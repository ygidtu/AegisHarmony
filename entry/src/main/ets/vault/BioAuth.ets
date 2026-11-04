// 生物识别解锁（人脸/指纹）——Aegis "生物识别槽" 的 HarmonyOS 实现。
//
// 设计（对齐 Android Aegis VaultFileCredentials.Biometric 语义）：
//   - HUKS 生成设备内 AES-256-GCM 密钥，认证保护（FACE|FINGERPRINT, ATL3 级），
//     新 enrolled 生物凭证自动作废旧密钥（KEY_AUTH_ACCESS_TYPE=INVALID_NEW_BIO_ENROLL）。
//   - 用该 HUKS 密钥把 vault 的 masterKey 包裹（encrypt）成 wrapped blob，
//     存应用沙箱 bio_slot.json（nonce + ct||tag，hex/base64）。
//   - 解锁：huks.initSession -> challenge -> userAuth 人脸/指纹 -> token ->
//     huks.finishSession 解出 masterKey -> VaultStore.unlockWithMasterKey。
//   - 该槽是本机专属，不参与备份导出（与 Android 行为一致，导出不含 type=2）。
//
// 权限：ohos.permission.ACCESS_BIOMETRIC（module.json5 已声明）。

import { huks } from '@kit.UniversalKeystoreKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hexDecode, hexEncode, b64Decode, b64Encode, utf8Decode, utf8Encode } from '../core/index';
import { frameworkPrimitives } from '../core/crypto/framework';

const DOMAIN = 0x0000;
const TAG = 'AegisBio';
const KEY_ALIAS = 'aegis_bio_master_wrap_v1';
const META_FILE = 'bio_slot.json';

interface BioMeta {
  nonce: string;      // hex 12B
  wrapped: string;    // base64（HUKS GCM 输出 = 密文 + 末尾16B tag）
  createdAt: number;
  fp?: string;        // sha256(masterKey) 前 16 hex；保管库换 key 后用于检测失配
}

export class BioUnavailableError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'BioUnavailableError';
  }
}

export class BioCanceledError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'BioCanceledError';
  }
}

/** 生物槽与当前保管库失配（重新导入导致 masterKey 变更） */
export class BioStaleError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'BioStaleError';
  }
}

export class BioAuth {
  private static metaPath: string = '';

  static init(filesDir: string): void {
    BioAuth.metaPath = `${filesDir}/${META_FILE}`;
  }

  /** 本机上是否已启用生物解锁槽 */
  static hasSlot(): boolean {
    try {
      return BioAuth.metaPath.length > 0 && fileIo.accessSync(BioAuth.metaPath);
    } catch (e) {
      return false;
    }
  }

  private static readMeta(): BioMeta | null {
    try {
      const file = fileIo.openSync(BioAuth.metaPath, fileIo.OpenMode.READ_ONLY);
      try {
        const buf = new ArrayBuffer(4096);
        const n = fileIo.readSync(file.fd, buf);
        const text = utf8Decode(new Uint8Array(buf, 0, n));
        return JSON.parse(text) as BioMeta;
      } finally {
        fileIo.closeSync(file);
      }
    } catch (e) {
      return null;
    }
  }

  private static writeMeta(m: BioMeta): void {
    const file = fileIo.openSync(
      BioAuth.metaPath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
    );
    try {
      fileIo.writeSync(file.fd, JSON.stringify(m));
    } finally {
      fileIo.closeSync(file);
    }
  }

  // ---------- HUKS 参数 ----------
  private static keyGenProperties(): huks.HuksParam[] {
    const ps: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE,
        value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      // 认证保护：人脸或指纹均可；新 enrolled 凭证作废旧密钥；10s 认证超时；本机认证；CE 存储级
      { tag: huks.HuksTag.HUKS_TAG_USER_AUTH_TYPE,
        value: huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FACE | huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FINGERPRINT },
      { tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_ACCESS_TYPE,
        value: huks.HuksAuthAccessType.HUKS_AUTH_ACCESS_INVALID_NEW_BIO_ENROLL },
      { tag: huks.HuksTag.HUKS_TAG_AUTH_TIMEOUT, value: 10 },
      { tag: huks.HuksTag.HUKS_TAG_USER_AUTH_MODE, value: huks.HuksUserAuthMode.HUKS_USER_AUTH_MODE_LOCAL },
      { tag: huks.HuksTag.HUKS_TAG_AUTH_STORAGE_LEVEL, value: huks.HuksAuthStorageLevel.HUKS_AUTH_STORAGE_LEVEL_CE },
      // 认证保护密钥必须声明 challenge 类型（缺失报 401 "challenge type not set in paramset"）
      { tag: huks.HuksTag.HUKS_TAG_CHALLENGE_TYPE, value: huks.HuksChallengeType.HUKS_CHALLENGE_TYPE_NORMAL },
    ];
    return ps;
  }

  private static cipherProperties(nonce: Uint8Array, purpose: number, aeTag: Uint8Array | null): huks.HuksParam[] {
    const ps: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
    ];
    if (aeTag !== null) {
      ps.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: aeTag });
    }
    return ps;
  }

  // ---------- userAuth 认证 ----------
  private static probeOne(tn: string, t: userAuth.UserAuthType, parts: string[]): void {
    try {
      const es = userAuth.getEnrolledState(t);
      parts.push(`${tn}:enrolled=${es.credentialCount}`);
    } catch (e) {
      const err = e as BusinessError;
      parts.push(`${tn}:enrolled_err=${err.code}`);
    }
    try {
      userAuth.getAvailableStatus(t, userAuth.AuthTrustLevel.ATL3);
      parts.push(`${tn}+ATL3:ok`);
    } catch (e) {
      const err = e as BusinessError;
      parts.push(`${tn}+ATL3:err=${err.code}`);
    }
    try {
      userAuth.getAvailableStatus(t, userAuth.AuthTrustLevel.ATL2);
      parts.push(`${tn}+ATL2:ok`);
    } catch (e) {
      const err = e as BusinessError;
      parts.push(`${tn}+ATL2:err=${err.code}`);
    }
  }

  /** 能力探测：返回可读的支持情况（写入 hilog 与错误消息辅助定位 401） */
  private static probeSupport(): string {
    const parts: string[] = [];
    BioAuth.probeOne('FP', userAuth.UserAuthType.FINGERPRINT, parts);
    BioAuth.probeOne('FACE', userAuth.UserAuthType.FACE, parts);
    const s = parts.join(' ');
    hilog.info(DOMAIN, TAG, 'bio probe: %{public}s', s);
    return s;
  }

  /** 单组合认证尝试（types + trust level 显式指定） */
  private static authenticateWith(
    challenge: Uint8Array, title: string, types: userAuth.UserAuthType[], level: userAuth.AuthTrustLevel
  ): Promise<Uint8Array> {
    const ap: userAuth.AuthParam = {
      challenge,
      authType: types,
      authTrustLevel: level,
    };
    const wp: userAuth.WidgetParam = { title };
    let instance: userAuth.UserAuthInstance;
    try {
      instance = userAuth.getUserAuthInstance(ap, wp);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'getUserAuthInstance failed: %{public}d %{public}s', err.code ?? -1, err.message ?? '');
      return Promise.reject(new BioUnavailableError(`auth init failed: ${err.code} ${err.message ?? ''}`));
    }
    return new Promise<Uint8Array>((resolve: (t: Uint8Array) => void, reject: (r: Object) => void) => {
      const cb: userAuth.IAuthCallback = {
        onResult: (res: userAuth.UserAuthResult): void => {
          hilog.info(DOMAIN, TAG, 'auth result=%{public}d tokenLen=%{public}d types=%{public}d lvl=%{public}d',
            res.result, res.token ? res.token.length : -1, types.length, level);
          if (res.result === userAuth.UserAuthResultCode.SUCCESS && res.token !== undefined) {
            resolve(res.token);
          } else if (res.result === userAuth.UserAuthResultCode.CANCELED) {
            reject(new BioCanceledError('认证已取消'));
          } else if (res.result === userAuth.UserAuthResultCode.TIMEOUT) {
            reject(new BioCanceledError('认证超时'));
          } else if (res.result === userAuth.UserAuthResultCode.NOT_ENROLLED) {
            reject(new BioUnavailableError('未录入人脸或指纹'));
          } else {
            reject(new Error(`认证失败 ${res.result}`));
          }
        },
      };
      instance.on('result', cb);
      try {
        instance.start();
      } catch (e) {
        const err = e as BusinessError;
        hilog.error(DOMAIN, TAG, 'auth start failed: %{public}d %{public}s', err.code ?? -1, err.message ?? '');
        reject(new BioUnavailableError(`auth start failed: ${err.code} ${err.message ?? ''}`));
      }
    });
  }

  /**
   * 认证阶梯：按 prefer 排序依次尝试（0=指纹优先，1=人脸优先，2=自动组合优先）。
   * 人脸 ATL3 失败自动降 ATL2（多数机型人脸仅 Class2）；组合模式兜底。
   * 用户取消/超时直接上抛，不再弹下一次。
   */
  private static async authenticate(
    challenge: Uint8Array, title: string, prefer: number = 2
  ): Promise<Uint8Array> {
    if (challenge.length === 0) {
      return Promise.reject(new BioUnavailableError('HUKS 未返回 challenge（会话参数不匹配）'));
    }
    const ch = new Uint8Array(challenge.length);
    ch.set(challenge);
    const safe: Uint8Array = ch.length > 32 ? ch.slice(ch.length - 32) : ch;
    hilog.info(DOMAIN, TAG, 'auth challenge len=%{public}d prefer=%{public}d', safe.length, prefer);

    const A3 = userAuth.AuthTrustLevel.ATL3;
    const A2 = userAuth.AuthTrustLevel.ATL2;
    const FP = userAuth.UserAuthType.FINGERPRINT;
    const FC = userAuth.UserAuthType.FACE;

    const ladder: userAuth.UserAuthType[][] = [];
    const levels: userAuth.AuthTrustLevel[] = [];
    // Mate 80 实测：[FP,FC] 组合模式直接 401（机型不支持组合），故全部用单类型。
    if (prefer === 0) {
      // 仅指纹
      ladder.push([FP]);      levels.push(A3);
    } else if (prefer === 1) {
      // 仅人脸：ATL3 失败自动降 ATL2（Class-2 人脸常见）
      ladder.push([FC]);      levels.push(A3);
      ladder.push([FC]);      levels.push(A2);
    } else {
      // 融合默认：人脸优先（用户指定顺序 人脸->指纹->密码）
      ladder.push([FC]);      levels.push(A3);
      ladder.push([FC]);      levels.push(A2);
      ladder.push([FP]);      levels.push(A3);
    }

    let lastErr: Error | null = null;
    for (let i = 0; i < ladder.length; i++) {
      try {
        return await BioAuth.authenticateWith(safe, title, ladder[i], levels[i]);
      } catch (e) {
        const err = e as Error;
        if (err instanceof BioCanceledError) {
          throw err;
        }
        lastErr = err;
        hilog.warn(DOMAIN, TAG, 'auth step(%{public}d) failed: %{public}s', i, err.message);
      }
    }
    if (lastErr !== null && lastErr.message.indexOf('401') >= 0) {
      lastErr = new Error(`${lastErr.message} [${BioAuth.probeSupport()}]`);
    }
    throw lastErr ?? new Error('生物认证失败');
  }

  private static huksError(stage: string, e: Error): Error {
    const err = e as BusinessError;
    hilog.error(DOMAIN, TAG, '%{public}s huks error: %{public}d %{public}s', stage, err.code ?? -1, err.message ?? '');
    return new Error(`${stage} 失败 (code ${err.code ?? '?'}): ${err.message ?? ''}`);
  }

  // ---------- 对外流程 ----------
  /** 启用：用 HUKS 认证密钥包裹 masterKey。需要用户先完成一次生物认证。 */
  static async enroll(masterKey: Uint8Array): Promise<void> {
    // 先删旧密钥（若有），保证幂等
    try {
      const empty: huks.HuksOptions = { properties: [] };
      await huks.deleteKeyItem(KEY_ALIAS, empty);
    } catch (e) {
      // 不存在则忽略
    }
    const gen: huks.HuksOptions = { properties: BioAuth.keyGenProperties() };
    try {
      await huks.generateKeyItem(KEY_ALIAS, gen);
    } catch (e) {
      throw BioAuth.huksError('生成生物密钥', e as Error);
    }
    const rand = cryptoFramework.createRandom();
    const nonceBlob = rand.generateRandomSync(12);
    if (!nonceBlob) {
      throw new Error('随机数生成失败');
    }
    const nonce = nonceBlob.data;
    const encProps = BioAuth.cipherProperties(nonce, huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, null);
    // 认证保护密钥：initSession 需带 auth 标签，并返回 challenge
    const initProps: huks.HuksParam[] = encProps.concat(BioAuth.authTags());
    const initOpt: huks.HuksOptions = { properties: initProps };
    let handle = 0;
    let challenge: Uint8Array = new Uint8Array(0);
    try {
      const sh = await huks.initSession(KEY_ALIAS, initOpt);
      handle = sh.handle;
      challenge = sh.challenge ?? new Uint8Array(0);
    } catch (e) {
      throw BioAuth.huksError('初始化生物加密会话', e as Error);
    }
    const token = await BioAuth.authenticate(challenge, '确认启用生物解锁');
    const finOpt: huks.HuksOptions = { properties: initProps, inData: masterKey };
    let out: Uint8Array;
    try {
      const r = await huks.finishSession(handle, finOpt, token);
      out = r.outData as Uint8Array;
    } catch (e) {
      throw BioAuth.huksError('包裹 masterKey', e as Error);
    }
    const fpBytes = await frameworkPrimitives().sha256(masterKey);
    const meta: BioMeta = {
      nonce: hexEncode(nonce),
      wrapped: b64Encode(out),
      createdAt: Date.now(),
      fp: hexEncode(fpBytes).slice(0, 16),
    };
    BioAuth.writeMeta(meta);
    hilog.info(DOMAIN, TAG, 'biometric enrolled, wrapped bytes=%{public}d', out.length);
  }

  private static authTags(): huks.HuksParam[] {
    const ps: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_USER_AUTH_TYPE,
        value: huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FACE | huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FINGERPRINT },
      { tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_ACCESS_TYPE,
        value: huks.HuksAuthAccessType.HUKS_AUTH_ACCESS_INVALID_NEW_BIO_ENROLL },
      { tag: huks.HuksTag.HUKS_TAG_AUTH_TIMEOUT, value: 10 },
      { tag: huks.HuksTag.HUKS_TAG_USER_AUTH_MODE, value: huks.HuksUserAuthMode.HUKS_USER_AUTH_MODE_LOCAL },
      { tag: huks.HuksTag.HUKS_TAG_AUTH_STORAGE_LEVEL, value: huks.HuksAuthStorageLevel.HUKS_AUTH_STORAGE_LEVEL_CE },
      { tag: huks.HuksTag.HUKS_TAG_CHALLENGE_TYPE, value: huks.HuksChallengeType.HUKS_CHALLENGE_TYPE_NORMAL },
    ];
    return ps;
  }

  /** 生物槽与当前 masterKey 是否失配（槽过期的判定） */
  static async isStale(masterKey: Uint8Array): Promise<boolean> {
    const meta = BioAuth.readMeta();
    if (meta === null || meta.fp === undefined) {
      return false;
    }
    const fp = hexEncode(await frameworkPrimitives().sha256(masterKey)).slice(0, 16);
    return fp !== meta.fp;
  }

  /** 生物槽是否与给定 masterKey 匹配（有 fp 且相等） */
  static async matches(masterKey: Uint8Array): Promise<boolean> {
    const meta = BioAuth.readMeta();
    if (meta === null || meta.fp === undefined) {
      return false;
    }
    const fp = hexEncode(await frameworkPrimitives().sha256(masterKey)).slice(0, 16);
    return fp === meta.fp;
  }

  /** 生物解锁：解出 masterKey（调用方交给 VaultStore.unlockWithMasterKey）。prefer: 1=人脸 0=指纹 2=人脸->指纹 */
  static async unlock(prefer: number = 2): Promise<Uint8Array> {
    const meta = BioAuth.readMeta();
    if (meta === null) {
      throw new BioUnavailableError('生物槽不存在');
    }
    const nonce = hexDecode(meta.nonce);
    const blob = b64Decode(meta.wrapped);
    if (blob.length < 16) {
      throw new BioUnavailableError('生物槽数据损坏');
    }
    const ct = blob.slice(0, blob.length - 16);
    const aeTag = blob.slice(blob.length - 16);
    const decProps = BioAuth.cipherProperties(nonce, huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, aeTag)
      .concat(BioAuth.authTags());
    const initOpt: huks.HuksOptions = { properties: decProps };
    let handle = 0;
    let challenge: Uint8Array = new Uint8Array(0);
    try {
      const sh = await huks.initSession(KEY_ALIAS, initOpt);
      handle = sh.handle;
      challenge = sh.challenge ?? new Uint8Array(0);
    } catch (e) {
      // 密钥不存在（被系统删除/恢复出厂）-> 清槽
      BioAuth.clearSlotQuietly();
      throw BioAuth.huksError('初始化生物解密会话', e as Error);
    }
    const token = await BioAuth.authenticate(challenge, '解锁 Aegis', prefer);
    const finOpt: huks.HuksOptions = { properties: decProps, inData: ct };
    try {
      const r = await huks.finishSession(handle, finOpt, token);
      const mk = r.outData as Uint8Array;
      if (mk.length !== 32) {
        throw new Error('生物槽解出的 masterKey 长度异常');
      }
      // 指纹校验：保管库被替换（重新导入/新建）后旧生物槽包裹的是旧 key，
      // 直接解 db 会得到 GCM 验签失败（17630001），这里提前给出明确错误。
      if (meta.fp !== undefined) {
        const fp = hexEncode(await frameworkPrimitives().sha256(mk)).slice(0, 16);
        if (fp !== meta.fp) {
          hilog.warn(DOMAIN, TAG, 'bio slot stale: fp mismatch');
          throw new BioStaleError('生物槽属于旧的保管库（已重新导入/更换），请用密码解锁后在设置中重新启用生物解锁');
        }
      }
      return mk;
    } catch (e) {
      if (e instanceof BioStaleError) {
        throw e;
      }
      throw BioAuth.huksError('生物解密 masterKey', e as Error);
    }
  }

  /** 关闭生物解锁：删密钥 + 删本地槽文件 */
  static async remove(): Promise<void> {
    try {
      const empty: huks.HuksOptions = { properties: [] };
      await huks.deleteKeyItem(KEY_ALIAS, empty);
    } catch (e) {
      // 已不存在则忽略
    }
    BioAuth.clearSlotQuietly();
    hilog.info(DOMAIN, TAG, 'biometric slot removed');
  }

  private static clearSlotQuietly(): void {
    try {
      if (fileIo.accessSync(BioAuth.metaPath)) {
        fileIo.unlinkSync(BioAuth.metaPath);
      }
    } catch (e) {
      // 忽略
    }
  }
}
