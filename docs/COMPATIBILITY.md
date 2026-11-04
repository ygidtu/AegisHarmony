# Aegis 备份格式与 2FA 兼容性契约

本文是 AegisHarmony 的**实现契约**，不是产品介绍。任何 Vault、备份导入/导出、OTP 实现都必须以此为准。

参考来源：

- `reference/vault.md`：上游 Aegis 的 Vault 格式说明
- `reference/aegis_plain.json`：明文备份，content v1
- `reference/aegis_encrypted.json`：密码加密备份（测试密码：`test`）
- `reference/aegis_plain_grouped_v2.json`：旧版 `group` 字段，content v2
- 上游 Android 源码：`VaultFile.java`、`Vault.java`、`VaultEntry.java`、`OtpInfo.java`、`Slot.java`、`PasswordSlot.java`、`CryptoUtils.java`

---

## 1. 兼容目标

必须同时满足：

1. **Android → HarmonyOS**：Android Aegis 导出的明文或密码加密备份，可在鸿蒙端完整导入。
2. **HarmonyOS → Android**：鸿蒙端导出的备份，可被 Android Aegis 重新导入。
3. **OTP 逐位一致**：相同 secret、算法、digits、period/counter、固定时间戳下，验证码与 Android 完全一致。
4. **语义一致**：条目的 `uuid`、`name`、`issuer`、`note`、`favorite`、`groups`、图标、OTP 参数不丢失。
5. **不要求字节级一致**：JSON 空白、字段顺序、加密 nonce、密文可以不同；重新导入后的语义必须一致。

---

## 2. 顶层结构

```json
{
  "version": 1,
  "header": {
    "slots": null,
    "params": null
  },
  "db": {
    "version": 3,
    "entries": [],
    "groups": [],
    "icons_optimized": true
  }
}
```

| 字段 | 类型 | 说明 |
|---|---|---|
| `version` | int | VaultFile 版本，当前 `1`；大于 1 拒绝 |
| `header` | object | 加密头；明文时 `slots`/`params` 为 `null` |
| `db` | object 或 string | 明文时为 content 对象；加密时为 Base64 密文字符串 |

加密时：

```json
{
  "version": 1,
  "header": {
    "slots": [
      {
        "type": 1,
        "uuid": "uuid-v4",
        "key": "hex",
        "key_params": {
          "nonce": "hex",
          "tag": "hex"
        },
        "n": 32768,
        "r": 8,
        "p": 1,
        "salt": "hex",
        "repaired": true,
        "is_backup": false
      }
    ],
    "params": {
      "nonce": "hex",
      "tag": "hex"
    }
  },
  "db": "Base64..."
}
```

判断明文/加密：

- `header.slots` 和 `header.params` 都为 `null` → 明文，`db` 是对象。
- 否则 → 加密，`db` 是 Base64 字符串。

---

## 3. Vault content

```json
{
  "version": 3,
  "entries": [],
  "groups": [],
  "icons_optimized": true
}
```

| 字段 | 类型 | 说明 |
|---|---|---|
| `version` | int | content 版本；当前 `3`；必须支持 `1/2/3` |
| `entries` | array | 条目，数组顺序就是自定义排序 |
| `groups` | array | 分组；旧版可能缺失 |
| `icons_optimized` | bool | 图标是否已优化；旧版可能缺失 |

### 3.1 Entry

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `type` | string | 是 | `totp` / `hotp` / `steam` / `motp` / `yandex` |
| `uuid` | string | 建议 | 条目 UUID v4；缺失时 Android 会生成新 UUID |
| `name` | string | 是 | 账户名 |
| `issuer` | string | 是 | 服务/发行方 |
| `note` | string | 否 | 备注；旧版缺失时按 `""` |
| `favorite` | bool | 否 | 收藏；旧版缺失时按 `false` |
| `icon` | string/null | 否 | Base64 图标 |
| `icon_mime` | string/null | 否 | `image/png` / `image/jpeg` / `image/svg+xml` |
| `icon_hash` | string/null | 否 | SHA-256(MIME 字节 + 图标字节)，hex 小写 |
| `info` | object | 是 | OTP 参数 |
| `groups` | array | 否 | 分组 UUID 列表 |
| `group` | string/null | 否 | 旧版单分组字段，v2 及更早 |

注意：

- `uuid` 是**条目 ID**，不是账户 ID；账户标识是 `issuer` + `name`。
- 不要按 `name`/`issuer` 去重或合并。
- `groups` 中引用了不存在的 group UUID 时，Android 会从 entry 中移除；鸿蒙端应保持一致。
- 旧版 `group` 字段：Android 按名称查找分组，找不到则创建新分组；新分组 UUID 是随机生成的，不需要与旧版 UUID 一致。

### 3.2 Group

```json
{
  "uuid": "uuid-v4",
  "name": "Personal"
}
```

---

## 4. OTP 参数

通用 `info`：

| 字段 | 类型 | 说明 |
|---|---|---|
| `secret` | string | Base32，大写，通常无 padding |
| `algo` | string | `SHA1` / `SHA256` / `SHA512` / `MD5` |
| `digits` | int | 1-10，常见 6/7/8 |

按类型：

| 类型 | 额外字段 | 默认/固定值 |
|---|---|---|
| `totp` | `period` | SHA1 / 6 / 30 |
| `hotp` | `counter` | SHA1 / 6 / 0 |
| `steam` | `period` | SHA1 / 5 / 30 |
| `motp` | `period`、`pin` | MD5 / 6 / 10 |
| `yandex` | `period`、`pin` | SHA256 / 8 / 30 |

### 4.1 必须复刻的兼容行为

1. **非 MOTP 条目的 MD5 修正**
   Android 在 `OtpInfo.fromJson` 中，如果 `type != "motp"` 且 `algo == "MD5"`，会强制改为 `SHA1`。鸿蒙端必须一致，否则老条目的验证码会不同。

2. **digits 范围**
   `1 <= digits <= 10`。不要固定 6。

3. **period 范围**
   `period > 0` 且 `period <= Integer.MAX_VALUE / 1000`。

4. **HOTP counter**
   `counter >= 0`，64 位大端。常规范围用 `number` 即可；极端大于 2^53 时使用 `BigInt`。

5. **Steam 字母表**
   `23456789BCDFGHJKMNPQRTVWXY`，5 位。

6. **MOTP**
   `timeBasedCounter = floor(seconds / period)`；`toDigest = counter + hexLower(secret) + pin`；MD5；hex 小写；取前 `digits` 位。

7. **Yandex**
   需要按原实现做 secret 长度/校验和、PIN 拼接、SHA-256、HMAC、offset、8 字节读取，并在读取前对 `periodHash[offset] &= 0x7f`。不要简单套普通 TOTP。

8. **10 位验证码的历史溢出**
   Aegis 的 `OTP.toString()` 使用 `int code = _code % (int) Math.pow(10, digits)`。`digits=10` 时 Java `int` 溢出。若要求逐位一致，需要复刻该行为；否则应在兼容测试中明确该边界并记录偏差。

---

## 5. 编码规则

| 数据 | 规则 |
|---|---|
| JSON 文件 | UTF-8 |
| `secret` | Base32，大写，无 padding；QR 解析时容忍空格和 `-` |
| hex 字段 | 小写 hex；解码时容忍大写 |
| `db` 密文 | 标准 Base64，带 padding |
| 图标 | 标准 Base64，带 padding |
| UUID | 小写 UUID v4 字符串 |
| 布尔 | JSON bool |
| `counter` | JSON number（Android 为 long） |

鸿蒙侧需要自实现 Base32/Hex；Base64 可用 `@kit.ArkTS` 的 `util.Base64Helper`。不要用 `btoa`/`atob` 处理 Unicode。

---

## 6. 加密格式

### 6.1 算法

- 内容加密：**AES-256-GCM**
- 主密钥：随机 32 字节
- 内容 nonce：12 字节；tag：16 字节
- 密码派生：**scrypt**
  - 参数从 slot 读取，不要硬编码
  - 常见：`N=32768, r=8, p=1`
  - 派生长度：32 字节
  - 密码编码：UTF-8 字节
- 无 AAD

### 6.2 密码槽

```json
{
  "type": 1,
  "uuid": "uuid-v4",
  "key": "hex",
  "key_params": { "nonce": "hex", "tag": "hex" },
  "n": 32768,
  "r": 8,
  "p": 1,
  "salt": "hex",
  "repaired": true,
  "is_backup": false
}
```

解密流程：

1. 对每个 `type=1` 的 PasswordSlot：
   - `key = scrypt(UTF8(password), salt, n, r, p, 32)`
   - 用 `key` 作为 AES-256-GCM 密钥，`key_params.nonce` 作为 IV，`key_params.tag` 作为 tag；
   - 解出 `masterKey`。
2. 找到能成功解出 32 字节 masterKey 的槽。
3. 用 masterKey 解密 `db`：
   - `db` Base64 解码得到密文；
   - `header.params.nonce` 作为 IV；
   - `header.params.tag` 作为 tag；
   - 解出 content JSON。

**必须遍历所有 PasswordSlot**，包括 `is_backup=true` 的槽。Aegis 导出时如果存在备份密码槽，会剥离普通密码槽，所以备份文件里可能只有备份密码槽。

### 6.3 AES-GCM 的 tag 处理

Aegis 将 tag 与密文分开存储。HarmonyOS `cryptoFramework` 的 GCM 解密通常要求 tag 位于密文末尾：

- 解密：`ciphertext || tag` 一起传入 `doFinal`。
- 加密：`doFinal` 返回的末尾 16 字节拆出来作为 `tag`，前面作为密文。

### 6.4 历史密码编码 bug

Aegis 旧版本对超过 64 字节的密码有一个编码 bug：

- `CryptoUtils.toBytesOld(char[])` 使用 `ByteBuffer.array()`，可能包含尾随零。
- 当 slot 的 `repaired=false` 且密码 UTF-8 长度 > 64 时，Android 会先试新编码，失败后再试旧编码。
- 鸿蒙端导入老备份时必须实现这个 fallback；否则少数老备份无法解密。
- 成功解密后可重新加密并设置 `repaired=true`，但不要改变原备份的语义。

### 6.5 scrypt 的鸿蒙实现

- `Crypto Architecture Kit` 的 `createKdf('SCRYPT')` + `ScryptSpec` 从 **API 18** 开始提供。
- `ScryptSpec` 需要 `maxMemory`。`N=32768, r=8` 约需 32 MiB；建议设置 64 MiB 或更高，并放到 `TaskPool` 执行，避免阻塞 UI。
- 不要为了让低端设备跑起来而降低 `N/r/p`，否则无法解密 Android 备份。
- 必须用 RFC 7914 向量和 `reference/aegis_encrypted.json`（密码 `test`）验证。

### 6.6 Slot 类型

| type | 名称 | 说明 |
|---|---|---|
| 0 | Raw | 原始 AES key 槽；当前 App 不直接用，但可解析 |
| 1 | Password | scrypt 密码槽 |
| 2 | Biometric | Android Keystore 包裹的主密钥；鸿蒙端无法解密 Android 生成的槽 |

- 备份导出会剥离 `type=2`。
- 直接拷贝内部 `aegis.json` 且只有 biometric slot 时，鸿蒙端无法解锁，必须回退密码或重新注册生物识别。
- 鸿蒙端自己生成的 biometric slot 可以用 HUKS 密钥，别名建议使用 slot UUID，保持与 Android 行为一致。

---

## 7. 版本与迁移

| 版本 | 特征 | 处理 |
|---|---|---|
| content v1 | 只有 `entries`，无 `groups`；entry 可能只有 `type/uuid/name/issuer/icon/info` | 补默认值；无分组 |
| content v2 | 使用 `group` 字符串字段 | 按名称迁移到 `groups`，创建新分组 UUID |
| content v3 | 使用 `groups` 数组、`icons_optimized` | 当前格式 |

规则：

- 顶层 `version > 1` 拒绝。
- content `version > 3` 拒绝；`<=3` 接受。
- `uuid` 缺失：生成新的随机 UUID（Android 行为）。
- `note` 缺失：`""`。
- `favorite` 缺失：`false`。
- `icon_mime`/`icon_hash` 缺失：按图标字节和 MIME 重新计算；无图标则为 null。
- 未知 `icon_mime`：忽略图标，但保留条目。
- 未知字段：建议保留到扩展字段，重新导出时尽量带回；不要因为未知字段拒绝整个条目。
- 单条 entry 解析失败时，应记录错误并继续处理其他条目，避免整个备份不可用。

---

## 8. 排序、账户标识、时间

### 8.1 排序

- `Vault` 内部是 `LinkedHashMap`，`entries` 数组顺序就是**自定义顺序**。
- 导入时**不要按名称重新排序**。
- UI 显示排序：
  - `CUSTOM`：保持数组顺序；
  - `ACCOUNT`：`name` 的 Java `compareToIgnoreCase`，再 `issuer`；
  - `ISSUER`：`issuer` 的 `compareToIgnoreCase`，再 `name`；
  - 反向排序：整体 reverse；
  - `USAGE_COUNT` / `LAST_USED`：使用本地统计（备份不含这些字段）；
  - 收藏永远置顶（`FavoriteComparator` 在最后应用）。
- 不要直接用 JS `localeCompare` 替代 Java `compareToIgnoreCase`；写一个 Java 风格比较器并做 golden test。

### 8.2 账户标识

- 条目 ID：`uuid`。
- 账户标识：`issuer` + `name`。
- QR label 解析：
  - `otpauth://totp/Issuer:account?...`：按第一个 `:` 分割；如果分割后不是两段，整段作为 account；
  - 没有 `:` 时，`issuer` 取 query 参数 `issuer`，没有则为空；
  - `issuer`/`account` 原样保留，不要 trim 或规范化。

### 8.3 时间

- 备份 JSON **没有日期/时间字段**。
- TOTP 使用 Unix epoch 秒，UTC；与本地时区无关。
- 备份文件名：`aegis-backup-yyyyMMdd-HHmmss.json`，本地时间；只影响文件名。
- 审计日志：epoch 毫秒，本地展示；不在备份内。
- 备份不包含 `usage_count` / `last_used`；迁移后这些统计会丢失，这是现有格式限制。

---

## 9. 导入/导出行为

### 9.1 Android 导出逻辑

- `VaultRepository.export` 使用当前 credentials。
- `creds.exportable()` 会：
  - 剥离 `BiometricSlot`；
  - 如果存在 `is_backup=true` 的 PasswordSlot，剥离普通 PasswordSlot。
- 加密导出使用新的随机 nonce；密文与上次不同。
- 明文导出直接输出 content 对象。

### 9.2 鸿蒙实现要求

- 导入时先判断明文/加密。
- 加密时遍历所有 PasswordSlot 尝试密码。
- 导出时：
  - 保持顶层 `version=1`、`header`、`db`；
  - 保持 content `version=3`、`entries`、`groups`、`icons_optimized`；
  - 加密时 `db` 为 Base64 字符串；
  - 明文时 `db` 为对象；
  - 保留 entry/group UUID；
  - 保留 `entries` 数组顺序；
  - 保留 `groups` 数组顺序（Android 内部是 `TreeSet<UUID>`，可选复刻 UUID 自然序）；
  - 保留 `is_backup`/`repaired` 语义；
  - 不要强制把明文改成加密，或反之。

### 9.3 重新导出的差异

允许：

- JSON 空白/缩进不同；
- 字段顺序不同；
- 加密 nonce/tag/密文不同；
- 分组数组顺序不同（如果不影响语义）。

不允许：

- 字段名变化；
- UUID 变化（除非原缺失）；
- secret/issuer/name/note/favorite 丢失；
- OTP 参数变化；
- 明文/加密模式被擅自改变。

---

## 10. 兼容性测试矩阵

至少覆盖：

| 用例 | 预期 |
|---|---|
| `aegis_plain.json` | 7 条 entry 全部导入；v1 默认值正确 |
| `aegis_encrypted.json` + 密码 `test` | 解密成功；content v1 解析成功 |
| `aegis_plain_grouped_v2.json` | 旧 `group` 字段迁移为 `groups`；分组名称保留 |
| 含 `groups` 的 v3 备份 | 分组 UUID、成员关系保留 |
| 含图标（PNG/JPEG/SVG） | 图标字节、MIME、hash 保留 |
| 含 Unicode/emoji 的 name/issuer/note | 原样保留 |
| 长密码 >64 字节 + `repaired=false` | 旧编码 fallback 可解密 |
| `is_backup=true` 槽 | 可解锁 |
| 多密码槽 | 任一正确密码可解锁 |
| biometric-only 内部 vault | 明确提示不可迁移；回退密码 |
| TOTP SHA1/SHA256/SHA512 | RFC 6238 向量通过 |
| HOTP | RFC 4226 向量通过 |
| Steam/MOTP/Yandex | 与 Android 固定时间戳逐位一致 |
| digits=6/7/8/9/10 | 记录 10 位历史溢出行为 |
| 损坏 JSON / 超大图标 / 恶意 scrypt 参数 | 不崩溃；有大小/参数上限 |

---

## 11. 鸿蒙实现注意事项

1. **不要把 secret 存成 string**：统一 `Uint8Array`；用完尽量清零。
2. **不要用 `Date` 的本地时区**：TOTP 只用 epoch 秒。
3. **不要在主线程跑 scrypt**：用 `TaskPool`。
4. **不要硬编码 slot 的 `n/r/p`**：从 JSON 读取。
5. **不要只试第一个密码槽**：遍历所有 `type=1`。
6. **不要忽略 `is_backup`**：备份密码槽可能就是唯一可用槽。
7. **不要重新编码图标**：保留原始字节，否则 `icon_hash` 失效。
8. **不要用 `localeCompare` 替代 Java 排序**：写自定义比较器。
9. **不要记录验证码/secret 到 hilog**：安全日志只记录条目 UUID/错误类型。
10. **不要默认加 `INTERNET` 权限**：Aegis 当前完全离线；加网络能力需要单独决策和隐私合规。
11. **备份解析要有上限**：限制 JSON 大小、图标大小、条目数、scrypt 参数，防止 DoS。
12. **生物识别失败要回退密码**：HUKS key 失效、录入变化、设备迁移都可能失败。

---

## 12. 参考 fixture 说明

| 文件 | 说明 |
|---|---|
| `reference/aegis_plain.json` | 明文，content v1，7 条 entry，无 groups/note/favorite |
| `reference/aegis_encrypted.json` | 密码加密，content v1；测试密码 `test`；scrypt N=32768/r=8/p=1 |
| `reference/aegis_plain_grouped_v2.json` | 明文，content v2，使用旧 `group` 字段 |
| `reference/vault.md` | 上游格式文档 |

这些 fixture 只用于兼容性测试，不要把它们当真实用户数据提交到生产资源。
