# M1 兼容性内核 · `core/` 设计文档

> 状态：设计稿（DevEco 到位前即可按本文移植为 ArkTS）。  
> 约束契约：`docs/COMPATIBILITY.md`（格式/算法/加密）。  
> 算法正确性证据：`tools/compat_probe/golden_vectors.json`（Python 原型已 PASS）。  
> 目标：不依赖 UI，完成 Vault/JSON/加密/OTP 的 Android 语义兼容。

---

## 0. 设计原则（来自 AGENTS.md / COMPATIBILITY §11）

- `core/` 纯逻辑，**禁止** import ArkUI / `UIAbility` / 页面上下文。
- secret 一律 `Uint8Array`，不用 `string`；用完尽量清零（安全）。
- TOTP 只用 epoch 秒，不用 `Date` 本地时区。
- 不在主线程跑 scrypt：放进 `TaskPool`。
- 不硬编码 slot 的 `n/r/p`；从 JSON 读取。
- 遍历**所有** `type=1` 密码槽（含 `is_backup=true`）。
- 不用 `localeCompare` 替代 Java `compareToIgnoreCase`；自写比较器。
- 日志只记条目 UUID / 错误类型，绝不记 secret / 验证码 / 密码。
- 解析加上限：JSON 大小、图标大小、条目数、scrypt 参数上限（防 DoS）。
- 单条 entry 解析失败 → 记录并继续，不整体失败。

---

## 1. 目录结构

```
entry/src/main/ets/core/
  encoding/
    base32.ts        // 解码/编码，容忍空格与 '-'，大写无 padding
    hex.ts           // 小写 hex 编解码（解码容忍大写）
    base64.ts        // 标准 Base64（带 padding），用 util.Base64Helper
  model/
    vault.ts         // VaultFile / VaultContent / VaultEntry / Group
    otp.ts           // OtpInfo 各类型参数与默认/固定值
    slot.ts          // Slot 联合类型（Raw=0 / Password=1 / Biometric=2）
  crypto/
    scrypt.ts        // createKdf('SCRYPT') + ScryptSpec（API 18+），TaskPool
    aes_gcm.ts       // AES-256-GCM，tag 处理（见 §4.3）
    slots.ts         // PasswordSlot 解密 -> masterKey；旧密码编码 fallback
  otp/
    totp.ts          // TOTP（含 SHA1/256/512，digits 1-10）
    hotp.ts          // HOTP（counter 64 位大端；>2^53 用 BigInt）
    steam.ts         // Steam：5 位，字母表 base-26
    motp.ts          // MOTP：MD5(counter+hexLower(secret)+pin)
    yandex.ts        // Yandex：SHA-256 + mask 0x7f（待 Android golden 比对）
    index.ts         // 工厂：按 type 分发到上述实现
  backup/
    parse.ts         // 明文/加密判定；JSON 解析；v1/v2/v3 迁移
    serialize.ts     // 导出（保留 UUID / 顺序 / is_backup / repaired 语义）
    migrate.ts       // v1/v2 -> v3 默认值补全与 group->groups 迁移
  index.ts           // 对外统一导出
```

---

## 2. 编码模块（`encoding/`）

```ts
// base32.ts
export function base32Decode(s: string): Uint8Array;   // 容忍空格/'-'，大写；非法字符抛错
export function base32Encode(data: Uint8Array): string; // 无 padding

// hex.ts
export function hexDecode(s: string): Uint8Array;       // 容忍大写
export function hexEncode(b: Uint8Array): string;       // 小写

// base64.ts —— 用 @kit.ArkTS 的 util.Base64Helper，不要 btoa/atob 处理 Unicode
import { util } from '@kit.ArkTS';
export function b64StdDecode(s: string): Uint8Array;
export function b64StdEncode(b: Uint8Array): string;
```

> 原型验证：`tools/compat_probe` 的 `base32_roundtrip = true`，Base32 算法已锁定。

---

## 3. 数据模型（`model/`）

```ts
// vault.ts
export interface VaultFile {
  version: 1;
  header: VaultHeader | null;   // 明文时 null
  db: VaultContent | string;    // 明文=对象；加密=Base64 字符串
}
export interface VaultHeader {
  slots: Slot[] | null;
  params: { nonce: string; tag: string } | null;
}
export interface VaultContent {
  version: 1 | 2 | 3;
  entries: VaultEntry[];        // 数组顺序 = 自定义排序，禁止重排
  groups: Group[];
  icons_optimized?: boolean;
}
export interface VaultEntry {
  type: 'totp' | 'hotp' | 'steam' | 'motp' | 'yandex';
  uuid?: string;                // 缺失则生成新 UUID v4（Android 行为）
  name: string;
  issuer: string;
  note?: string;                // 缺失 -> ""
  favorite?: boolean;           // 缺失 -> false
  icon?: string | null;
  icon_mime?: string | null;
  icon_hash?: string | null;
  info: OtpInfo;
  groups?: string[];            // UUID 列表
  group?: string | null;        // 旧版单分组字段（v2 及更早）
}
export interface Group { uuid: string; name: string; }
```

```ts
// otp.ts —— 通用 info + 各类型额外字段/默认值
export interface OtpInfo {
  secret: string;               // Base32 大写无 padding
  algo: 'SHA1' | 'SHA256' | 'SHA512' | 'MD5';
  digits: number;               // 1..10
}
// 类型默认/固定值（契约 §4.2）
//   totp:   period 默认 30
//   hotp:   counter 默认 0
//   steam:  period 30, digits 5, algo SHA1
//   motp:   period 10, digits 6, algo MD5, 额外 pin
//   yandex: period 30, digits 8, algo SHA256, 额外 pin
```

```ts
// slot.ts
export type Slot =
  | { type: 0; raw: ... }                                  // Raw（可解析，不直接用）
  | { type: 1; uuid: string; key: string; key_params: {nonce:string;tag:string};
      n:number; r:number; p:number; salt:string; repaired:boolean; is_backup:boolean }
  | { type: 2; uuid: string; ... };                        // Biometric：鸿蒙无法解密 Android 槽
```

---

## 4. 加密模块（`crypto/`）

### 4.1 scrypt（`scrypt.ts`）

```ts
import { cryptoFramework } from '@kit.DeviceSecurityKit'; // 或对应 Crypto Architecture Kit 包名
export async function scryptKdf(
  password: string, salt: Uint8Array, n: number, r: number, p: number, dklen = 32
): Promise<Uint8Array> {
  const kdf = cryptoFramework.createKdf('SCRYPT');
  const spec: cryptoFramework.ScryptSpec = {
    n, r, p,
    salt: { data: salt },
    keySize: dklen * 8,
    maxMemory: 64 * 1024 * 1024,   // 覆盖 N=32768,r=8(~32MiB)；放 TaskPool
  };
  const pw: cryptoFramework.DataBlob = { data: new TextEncoder().encodeInto(password) };
  return (await kdf.generateSecret(pw, spec)).data;
}
```

- 用 `TaskPool` 包裹（见 `crypto/worker` 或调用方），避免阻塞 UI。
- **不要**为低端设备降低 `n/r/p`（否则解不开 Android 备份）。

### 4.2 密码槽解密 + masterKey（`slots.ts`）

```ts
// 遍历所有 type=1 槽（含 is_backup=true）；任一成功解出 32 字节 masterKey 即可
export async function deriveMasterKey(
  slots: Slot[], password: string
): Promise<Uint8Array> {
  for (const s of slots) {
    if (s.type !== 1) continue;
    const derived = await scryptKdf(password, hexDecode(s.salt), s.n, s.r, s.p);
    try {
      const mk = aesGcmDecrypt(derived,
        hexDecode(s.key_params.nonce),
        hexDecode(s.key),                 // 加密的 masterKey
        hexDecode(s.key_params.tag));
      if (mk.length === 32) return mk;
    } catch { /* 试下一个槽 */ }
  }
  throw new Error('NO_USABLE_PASSWORD_SLOT');
}
```

### 4.3 AES-256-GCM（`aes_gcm.ts`）

```ts
// 解密：cryptoFramework 的 GCM 通常要求 tag 位于密文末尾
export function aesGcmDecrypt(key: Uint8Array, iv: Uint8Array,
                              ciphertext: Uint8Array, tag: Uint8Array): Uint8Array {
  const cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7'); // 确认 GCM 是否需 padding 标识
  const params: cryptoFramework.GcmParamsSpec = {
    iv: { data: iv },
    aad: { data: new Uint8Array(0) },
    authTag: { data: tag },               // 或把 tag 拼到 ciphertext 末尾再 doFinal
  };
  cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKeyFrom(key), params);
  return cipher.doFinal({ data: ciphertext }).data;
}
// 加密：doFinal 返回末尾 16 字节拆出作为 tag
```

- Aegis 把 tag **单独**存于 `header.params.tag` / `slot.key_params.tag`；`db` 本身是纯密文，解密时不要把 `db` 末尾 16 字节当 tag（原型已验证：`ct = db_bytes` 整体）。
- 导出时按鸿蒙习惯：密文 `||` tag 一起 `doFinal`，再拆 tag。

### 4.4 旧密码编码 fallback（`slots.ts`）

- 当 `slot.repaired === false` 且密码 UTF-8 长度 > 64：先试新编码（UTF-8 直转），失败再试旧编码（`CryptoUtils.toBytesOld` 的 `ByteBuffer.array()` 尾随零 bug）。
- 鸿蒙端必须实现该 fallback，否则少数老备份解不开（契约 §6.4）。
- 成功解密后可重加密并设置 `repaired=true`，但不改变原备份语义。

---

## 5. OTP 模块（`otp/`）

统一签名（返回 `string`，已补零到 `digits`）：

```ts
export interface OtpContext { timestamp?: number; } // 不传则用系统 epoch 秒
export function generate(entry: VaultEntry, ctx?: OtpContext): string;
```

关键兼容点（契约 §4.1）：

1. **非 MOTP 的 MD5 修正**：`type !== 'motp' && algo === 'MD5'` → 强制改为 `'SHA1'`。
2. **digits 1..10**，不固定 6。
3. **TOTP**：`counter = floor(epoch / period)`；UTC。
4. **HOTP**：counter 64 位大端；极端 `>2^53` 用 `BigInt`。
5. **Steam**：字母表 `23456789BCDFGHJKMNPQRTVWXY`（**26 字符，base-26**），5 位（原型已修正此坑）。
6. **MOTP**：`toDigest = counter + hexLower(secret) + pin`；MD5；hex 小写；取前 `digits` 位。
7. **Yandex**：secret（hex）拼接 PIN → SHA-256 → HMAC → offset → 读取前 `periodHash[offset] &= 0x7f` → 8 字节读取。**待 Android golden 比对**（原型已实现但标记 UNVERIFIED）。
8. **10 位历史溢出**：Aegis 用 `int code = _code % 10^digits`，digits=10 时 Java `int` 溢出。如需逐位一致需复刻；否则在兼容测试中明确该边界。

> 原型证据：`otp_rfc.all_ok = true`（HOTP RFC 4226 6 位 + TOTP RFC 6238 8 位）；真实 fixture 7 条条目 TOTP/HOTP/Steam 验证码已成功生成。

---

## 6. 备份模块（`backup/`）

### 6.1 解析 / 导入（`parse.ts`）

```ts
export function isEncrypted(v: VaultFile): boolean {
  return v.header?.slots != null && v.header?.params != null;
}
// 明文：db 为对象，直接走 migrate
// 加密：db 为 Base64 -> aesGcmDecrypt(masterKey,...) -> JSON -> migrate
export async function importVault(raw: string, password?: string): Promise<VaultContent>;
```

- 顶层 `version > 1` 拒绝。
- content `version > 3` 拒绝；`<=3` 接受。
- 遍历所有 PasswordSlot 尝试密码（含 `is_backup`）。
- 密码错误 → 快速失败，不泄露信息。

### 6.2 版本迁移（`migrate.ts`）

| 来源 | 处理 |
|---|---|
| v1 | 只有 entries，无 groups；补 `note=""` / `favorite=false` / 无分组 |
| v2 | 旧 `group` 字符串字段 → 按名称迁移到 `groups`，创建新分组 UUID |
| v3 | 当前格式 |

- `uuid` 缺失 → 生成新随机 UUID v4。
- `icon_mime`/`icon_hash` 缺失 → 按图标字节 + MIME 重算；无图标为 null。
- **未知字段保留**（扩展字段），重导出尽量带回；不因未知字段拒整个条目。
- 单条 entry 失败 → 记录错误并继续。

### 6.3 导出 / 序列化（`serialize.ts`）

- 保留顶层 `version=1` / `header` / `db`；content `version=3` / `entries` / `groups` / `icons_optimized`。
- 保留 entry/group UUID、`entries` 数组顺序、`groups` 顺序、`is_backup`/`repaired` 语义。
- 加密：`db` 为 Base64；明文：`db` 为对象。
- 不擅自切换明文/加密模式。
- 导出剥离 `type=2`（Biometric）槽；若存在 `is_backup=true` 槽则剥离普通密码槽（契约 §9.1）。

### 6.4 允许 / 不允许的差异（契约 §9.3）

允许：JSON 空白/缩进、字段顺序、加密 nonce/tag/密文、分组数组顺序。
不允许：字段名变化、UUID 变化（除非原缺失）、secret/issuer/name/note/favorite 丢失、OTP 参数变化、明文/加密模式擅自改变。

---

## 7. 兼容性测试计划（golden）

> 所有向量来源：`tools/compat_probe/golden_vectors.json`（已 PASS）+ `reference/` 三份 fixture + RFC 4226/6238。

| 用例 | 验证方式 | 状态 |
|---|---|---|
| Base32 往返 | 原型 `base32_roundtrip` | ✅ 已锁定 |
| HOTP RFC 4226（6 位） | 原型 `otp_rfc.hotp` | ✅ 已锁定 |
| TOTP RFC 6238（SHA1 8 位） | 原型 `otp_rfc.totp` | ✅ 已锁定 |
| scrypt + AES-GCM 解密 `aegis_encrypted.json`(test) | 原型 `crypto.decrypt...=true`，解出 7 条 | ✅ 已锁定 |
| 真实 fixture 7 条 OTP 生成 | 原型 `fixture.entries[].sample_code` | ✅ 已锁定 |
| Steam base-26 | 原型已修正并生成 `V7FXP` | ✅ 已锁定 |
| MOTP / Yandex | 按契约实现 | ⚠️ 待 Android golden 比对 |
| v1/v2/v3 迁移 | `aegis_plain*.json` 三份 fixture | ⏳ 移植后用 Hypium 单测 |
| 长密码 >64 + repaired=false fallback | 需老备份样本 | ⏳ 待样本 |
| 10 位 digits 溢出 | RFC 边界测试 | ⏳ 待决策 |
| 恶意 scrypt 参数 / 超大图标 | 上限防护 | ⏳ 移植后 |

**ArkTS 移植验收门槛**：上述 ✅ 项必须用 Hypium 单测逐位复现；⚠️ 项需在 DevEco 到位后补 Android golden 比对。

---

## 8. 与上游 Android 的差异/注意

- 生物识别槽（`type=2`）鸿蒙无法解密 Android 生成；备份导出剥离，常规备份不受影响；失败回退密码。
- 排序：`CUSTOM` 保持数组顺序；`ACCOUNT`/`ISSUER` 用 Java 风格 `compareToIgnoreCase` 自写比较器（不与 `localeCompare` 混用）。
- 时间：备份无日期字段；TOTP 用 UTC epoch 秒；备份文件名用本地时间（仅影响文件名）。
- 图标：保留原始字节，不重新编码，否则 `icon_hash` 失效。
