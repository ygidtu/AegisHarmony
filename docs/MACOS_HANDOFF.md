# AegisHarmony macOS 交接说明与实施规划

> 交接对象：macOS 开发机 / 接手的开发 Agent  
> 工程路径：任意目录均可，本文以 `~/projects/AegisHarmony` 代指。  
> 当前状态：**工程骨架已完成，尚未在真实 HarmonyOS 工具链上编译验证**  
> 阅读顺序：`README.md` → 本文 → `docs/COMPATIBILITY.md` → `docs/ENVIRONMENT.md` → `AGENTS.md`

---

## 1. 交接摘要

### 1.1 项目是什么

AegisHarmony 是把开源 Android 2FA 应用 **Aegis Authenticator** 的核心能力迁移到 **原生鸿蒙（HarmonyOS NEXT / Stage 模型 / ArkTS / ArkUI）** 的工程。

目标不是做 WebView、Flutter、React Native、uni-app 或 Android 兼容容器，而是：

- ArkUI 原生 UI；
- ArkTS 原生业务逻辑；
- 必要时用 C++ NAPI 补足性能/算法；
- 使用 HarmonyOS 原生 Kit：Crypto Architecture Kit、HUKS、User Authentication Kit、Scan Kit、Core File Kit、Notification Kit 等。

### 1.2 当前已经有什么

已在 `~/projects/AegisHarmony` 创建可被 DevEco Studio 打开的 Stage 模型骨架：

- `AppScope/app.json5`
- 根 `build-profile.json5`、`hvigorfile.ts`、`oh-package.json5`
- `hvigor/hvigor-config.json5`
- `entry` HAP 模块
- `EntryAbility.ets`
- `pages/Index.ets`
- 浅色/深色资源、应用图标
- 相机/生物识别/防截屏/文件持久化权限声明
- `otpauth://` / `otpauth-migration://` 深链占位
- `docs/COMPATIBILITY.md`：备份格式与 2FA 兼容性契约
- `reference/`：Aegis 上游格式文档 + 3 份测试备份
- `scripts/check-env.sh` / `scripts/build-debug.sh`
- `AGENTS.md`：给接手 Agent 的操作规则

### 1.3 当前没有什么

- 没有 Vault 数据模型、加密/解密、TOTP 生成。
- 没有备份导入/导出。
- 没有解锁页、列表、编辑、设置等真实 UI。
- 没有 Scan Kit、HUKS、生物识别、自动备份的真实调用。
- 没有 `BackupExtensionAbility`、服务卡片、分享接收。
- 没有在 DevEco Studio / hvigor 上编译过。
- 没有 Git 提交历史（当前目录不是 Git 仓库）。

### 1.4 最重要的交接结论

**macOS 接手后的第一件事不是写功能，而是把工程编译起来并跑通空页面。**

当前工程是“结构正确、内容待填”的骨架。由于 Linux 机器没有 DevEco Studio / ohpm / hvigorw / hdc，骨架的 `module.json5`、`build-profile.json5`、ArkTS 语法都需要在 macOS 的真实工具链上做第一次验证。**在 M0 构建通过之前，不要开始 M1 的 Vault/OTP 实现。**

---

## 2. 项目目标与范围

### 2.1 必须实现（MVP）

1. 解锁一个本地加密 Vault（密码；后续加生物识别）。
2. 读取 Android Aegis 导出的 JSON 备份：
   - 明文；
   - 密码加密；
   - 旧版 content v1/v2；
   - 分组、图标、备注、收藏。
3. 生成 TOTP/HOTP/Steam/MOTP/Yandex 验证码。
4. 导出与 Android Aegis 语义兼容的备份。
5. 基础 UI：条目列表、搜索、排序、分组、条目详情、添加/编辑、设置。
6. 防截屏、剪贴板清理、自动锁。

### 2.2 应该实现（完整版）

1. 二维码扫码/相册识码/二维码生成。
2. 生物识别解锁（HUKS + UserAuthenticationKit）。
3. 自动备份到用户选择的目录。
4. Aegis/Google 迁移 QR/2FAS/andOTP/Bitwarden/Ente/Proton/Stratum/Plain text 等文件型导入器。
5. `otpauth://` 深链、分享接收图片/文本。
6. 换机/OTA 场景的 `BackupExtensionAbility`。

### 2.3 明确不做 / 降级

| 项目 | 处理 |
|---|---|
| Root 导入其他应用私有数据库 | 不做；改为用户导出文件/二维码 |
| Android 控制中心 TileService 完全等价 | 不做；用服务卡片/快捷方式/应用内入口 |
| Panic Responder 广播完全等价 | 不做；用应用链接/快捷方式/应用内触发 |
| Android BackupAgent/云备份完全等价 | 不做完全等价；用应用内备份 + `BackupExtensionAbility` |
| 备份文件字节级完全一致 | 不要求；只要求语义兼容、可被 Android 重新导入 |
| WebView / 跨平台容器 / Android 运行时 | 明确禁止 |
| 推送 | 默认不做；Aegis 当前无 FCM，通知服务也禁用 |

---

## 3. 当前工程状态

### 3.1 文件清单

```text
AegisHarmony/
├── AGENTS.md
├── AppScope/
│   ├── app.json5
│   └── resources/base/
│       ├── element/string.json
│       └── media/app_icon.png
├── build-profile.json5
├── docs/
│   ├── BUILD_ENV.md
│   ├── COMPATIBILITY.md
│   ├── ENVIRONMENT.md
│   └── MACOS_HANDOFF.md
├── entry/
│   ├── build-profile.json5
│   ├── hvigorfile.ts
│   ├── oh-package.json5
│   └── src/main/
│       ├── ets/
│       │   ├── entryability/EntryAbility.ets
│       │   └── pages/Index.ets
│       ├── module.json5
│       └── resources/
│           ├── base/element/{string,color}.json
│           ├── base/media/{app_icon,startIcon}.png
│           ├── base/profile/main_pages.json
│           └── dark/element/color.json
├── hvigor/hvigor-config.json5
├── hvigorfile.ts
├── oh-package.json5
├── README.md
├── reference/
│   ├── aegis_encrypted.json
│   ├── aegis_plain.json
│   ├── aegis_plain_grouped_v2.json
│   └── vault.md
└── scripts/
    ├── build-debug.sh
    └── check-env.sh
```

### 3.2 关键配置

| 配置 | 值 | 说明 |
|---|---|---|
| `bundleName` | `org.beemdevelopment.aegis.hm` | 移植版后缀，与上游包名隔离（同机会冲突，已定） |
| `versionName` | `0.1.0` | 骨架版本 |
| `compatibleSdkVersion` | `5.1.0(18)` | API 18 才有原生 scrypt |
| `targetSdkVersion` | `6.0.0(20)` | 按 API 20 行为 |
| `modelVersion` | `6.0.0` | 需要 DevEco Studio 6.0.0+ |
| `deviceTypes` | `phone`, `tablet` | 后续可加 wearable |
| 网络权限 | 未申请 | 保持 Aegis 离线属性 |

### 3.3 已知的“未验证点”

这些不是已知 bug，而是**必须在 macOS 首次构建时确认**的点：

1. `module.json5` 的权限声明是否全部被当前 SDK 接受。
2. `otpauth://` / `otpauth-migration://` 的 `skills` 配置是否能正确匹配。
3. `EntryAbility.ets` 中 `AppStorage.setOrCreate` 的写法和泛型是否需要调整。
4. `Index.ets` 的 ArkUI 语法是否在当前 API 版本通过严格编译。
5. `entry/build-profile.json5` 是否需要补充 `buildOptionSet` / `obfuscation`。
6. `modelVersion: 6.0.0` 与 macOS 安装的 DevEco 版本是否匹配。
7. `signingConfig: "default"` 在 `signingConfigs: []` 下是否需要 DevEco 自动签名。
8. 应用图标是否需要 layered image / 自适应图标格式。

**处理原则：M0 阶段只修构建/运行问题，不写业务功能。**

---

## 4. 目标架构

### 4.1 推荐分层

```text
entry/                          UI + Ability + 平台能力适配
  ets/
    entryability/               UIAbility
    pages/                      页面
    components/                 UI 组件
    viewmodels/                 页面状态/交互
    platform/                   HUKS、ScanKit、FilePicker、Notification 封装
    core/                       ★ 纯逻辑，禁止 import UI/Ability
      encoding/                 Base32/Hex/Base64
      model/                    Vault/Entry/Group/OTP 参数
      crypto/                   scrypt/AES-GCM/slots
      otp/                      TOTP/HOTP/Steam/MOTP/Yandex
      backup/                   JSON 导入/导出/版本迁移
      importers/                其他认证器导入器
    tests/                      Hypium 单测/兼容性测试
```

### 4.2 分层规则

- `core/` 不依赖 ArkUI、不依赖 `UIAbility`、不依赖页面上下文。
- `core/` 的输入输出尽量是 `Uint8Array`、纯对象、纯函数。
- `platform/` 只做系统 Kit 适配，不写业务规则。
- UI 只调用 viewmodel/core，不直接做 crypto。
- 任何 secret 不进入日志、AppStorage、Preferences。

### 4.3 为什么先不拆 HAR

MVP 阶段可以先把 `core/` 放在 `entry` 内，减少模块配置成本。等 M1 兼容性内核稳定后，再抽出 `core` HAR 供测试/复用。不要一开始就拆多模块，先把构建跑通。

---

## 5. macOS 开发环境配置

### 5.1 推荐配置

| 组件 | 要求 |
|---|---|
| macOS | macOS 13+ 推荐；Apple Silicon 或 Intel 均可 |
| 内存 | 16 GB 推荐，8 GB 最低 |
| 磁盘 | 100 GB 可用 |
| IDE | **DevEco Studio 6.0.0 Release 或更新** |
| HarmonyOS SDK | **API 20（6.0.0）或更新** |
| JDK | 6.0/6.1 用 JDK 17；26.0.0 用 JDK 21；用工具链自带 |
| Node.js | 6.1.x 为 18.20.1；26.0.0 为 24.14.1；用工具链自带 |
| 华为账号 | 下载 SDK、调试签名、上架需要 |
| 设备 | HarmonyOS 6.0+ 真机，或 API 20+ 模拟器 |

> **不要用系统全局的 Node/JDK 覆盖 DevEco 自带版本。** 这是 macOS 上最常见的一类构建失败原因。

### 5.2 安装步骤

1. 从华为开发者联盟下载 **DevEco Studio 6.0.0+ macOS 版**（Apple Silicon 选 arm64，Intel 选 x64）。
2. 拖入 `/Applications`，首次打开如被 Gatekeeper 拦截，右键 → Open。
3. 首次启动选择 **Do not import settings**。
4. 登录华为账号。
5. 进入 `DevEco Studio > Preferences/Settings > SDK`，确认已安装 **HarmonyOS SDK API 20+**。
6. 打开 `Help > Diagnostic Tools > Diagnose Development Environment`，确保通过。
7. 如在中国大陆，配置代理/镜像，避免 SDK/ohpm 依赖下载失败。

### 5.3 可选：把命令行工具加入 PATH

DevEco Studio 自带 Node、ohpm、hvigor、hdc。macOS 默认 shell 是 zsh，可在 `~/.zshrc` 中加入：

```bash
export DEVECO_HOME="/Applications/DevEco-Studio.app/Contents"

# 路径可能随版本变化，先确认存在
export PATH="$DEVECO_HOME/tools/ohpm/bin:$PATH"
export PATH="$DEVECO_HOME/tools/hvigor/bin:$PATH"
export PATH="$DEVECO_HOME/tools/node/bin:$PATH"
```

`hdc` 在 SDK 的 `toolchains` 下，路径随 SDK 版本变化。用：

```bash
find "$HOME/Library/Huawei" -name hdc -type f 2>/dev/null
```

找到后加入 PATH，例如：

```bash
export PATH="$HOME/Library/Huawei/Sdk/HarmonyOS-NEXT/openharmony/toolchains:$PATH"
```

验证：

```bash
node -v
ohpm -v
hvigorw -v
hdc version
java -version
```

如果 `hvigorw` 报 `Unable to find 'DEVECO_SDK_HOME'`：

```bash
export DEVECO_SDK_HOME="$(dirname "$(dirname "$(find "$HOME/Library/Huawei" -path '*/sdk/default' -type d | head -n 1)")")"
```

更稳妥的方式是直接使用 DevEco 的 Terminal，或在 DevEco 中查看 `Help > About HarmonyOS SDK` 的 SDK 路径，再设置 `DEVECO_SDK_HOME` 指向该 SDK 根目录。

### 5.4 镜像（可选）

```bash
ohpm config set registry https://ohpm.openharmony.cn/ohpm/
npm config set registry https://repo.huaweicloud.com/repository/npm/
npm config set "@ohos:registry" https://repo.harmonyos.com/npm/
```

### 5.5 真机准备

1. 设备升级到 HarmonyOS 6.0+（至少 API 18）。
2. 设置 > 关于本机，连续点击版本号开启开发者模式。
3. 设置 > 系统和更新 > 开发人员选项，打开 USB 调试。
4. USB 连接 Mac，设备上信任电脑。
5. `hdc list targets` 能看到设备。

### 5.6 模拟器

- DevEco Studio 6.0+ 的 Device Manager 创建 Phone/Tablet，API 20+ 镜像。
- Apple Silicon 优先使用 arm64 镜像。
- 模拟器不支持相机/生物识别等能力时，用真机验证对应功能。

---

## 6. macOS 第一次构建与运行

### 6.1 拷贝工程

把整个 `AegisHarmony` 目录拷到 macOS，例如：

```bash
rsync -av /path/to/AegisHarmony ~/projects/AegisHarmony
cd ~/projects/AegisHarmony
```

保持 LF 换行；不要用会改换行符的编辑器批量转换。

### 6.2 环境自检

```bash
bash scripts/check-env.sh
```

要求：

- `node`、`java`、`ohpm`、`hvigorw`、`hdc` 都能找到；
- Node/JDK 是工具链推荐版本；
- `DEVECO_SDK_HOME` 指向正确 SDK；
- 工程关键文件都存在。

### 6.3 打开工程

1. DevEco Studio → `File > Open` → 选择 `AegisHarmony`。
2. 等待 Hvigor Sync。
3. 如果提示 SDK 缺失，安装 API 20+。
4. 如果提示 `modelVersion` 不匹配，升级 DevEco Studio；不要优先降级工程。
5. 如果提示签名配置缺失：`File > Project Structure > Signing Configs` → 勾选自动签名。

### 6.4 构建

```bash
cd ~/projects/AegisHarmony
ohpm install
ohpm install entry
hvigorw clean --no-daemon
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

或者：

```bash
bash scripts/build-debug.sh
```

产物：

```text
entry/build/default/outputs/default/entry-default-signed.hap
```

未配置签名时可能只有 unsigned HAP，不能安装到真机。

### 6.5 运行

DevEco 中选择设备 → Run。

或命令行：

```bash
hdc list targets
hdc file send entry/build/default/outputs/default/entry-default-signed.hap /data/local/tmp/
hdc shell bm install -p /data/local/tmp/entry-default-signed.hap
hdc shell aa start -a EntryAbility -b org.beemdevelopment.aegis.hm
```

### 6.6 M0 验收标准

- `scripts/check-env.sh` 通过。
- `hvigorw assembleHap` 成功。
- 空页面可启动，显示 `Aegis for HarmonyOS`。
- 无崩溃、无 ArkTS 编译错误。
- 记录实际版本到 `docs/BUILD_ENV.md`。
- 把当前骨架提交到 Git（建议新建仓库/初始 commit）。

**M0 不通过，不进入 M1。**

---

## 7. 迁移设计要点

### 7.1 数据格式

完整契约见 `docs/COMPATIBILITY.md`。关键点：

- 顶层 `version=1`、`header`、`db`。
- content `version=3`、`entries`、`groups`、`icons_optimized`。
- content v1/v2/v3 都要支持。
- `entries` 数组顺序 = 自定义排序，导入时不要重排。
- `uuid` 是条目 ID，不是账户 ID；账户标识是 `issuer` + `name`。
- `secret` 是 Base32 大写无 padding；hex 小写；`db` 是 Base64。
- 加密：AES-256-GCM + scrypt；密码 UTF-8。
- 密码槽要遍历所有 `type=1`，包括 `is_backup=true`。
- 必须兼容旧密码编码 bug（>64 字节 + `repaired=false`）。
- 不要求字节级一致，只要求语义兼容、可被 Android 重新导入。

### 7.2 2FA 算法

- HMAC-SHA1/SHA256/SHA512：`cryptoFramework.createMac('HMAC|SHA1')` 等。
- HMAC 密钥用 `createSymKeyGenerator('HMAC')` + `convertKey` 导入任意长度 secret，避免 `HMAC|SHA1` 生成器的长度限制。
- MD5：`createMd('MD5')`，用于 MOTP。
- TOTP：`floor(epochSeconds / period)`；UTC，不做时区转换。
- HOTP：8 字节大端 counter。
- Steam：5 位字母表。
- MOTP：`counter + hexLower(secret) + pin` 的 MD5，取前 digits。
- Yandex：按原实现，注意 secret 校验、PIN 拼接、首字节 mask、8 字节读取。
- 非 MOTP 的 MD5 要强制改成 SHA1（复刻 Android 兼容逻辑）。
- digits 1-10；10 位存在 Java int 溢出历史行为，需测试并决定是否复刻。

### 7.3 加密

- scrypt：`createKdf('SCRYPT')` + `ScryptSpec`，API 18+。
- `maxMemory` 至少 64 MiB；`N=32768, r=8` 约 32 MiB；放 `TaskPool`。
- 不要降低 N/r/p 来适配低端设备，否则无法解密 Android 备份。
- AES-GCM：HarmonyOS 解密通常要求 tag 拼在密文末尾；加密后拆出最后 16 字节作为 tag。
- 密码槽的 `nonce`/`tag` 是 hex；`db` 是 Base64。

### 7.4 生物识别 / 密钥

- 密码槽：scrypt 派生 key，不存储密码。
- 生物识别槽：HUKS 生成受用户认证保护的 AES key，别名用 slot UUID；UserAuthenticationKit 获取认证 token。
- Android 生成的 biometric slot 无法在鸿蒙解密；备份导出会剥离，常规备份不受影响。
- 生物识别失败、录入变化、HUKS key 失效时回退密码。
- 不要将 master key / secret 放入 Preferences / AppStorage / 日志。

### 7.5 UI

- ArkUI 声明式：`@Entry`、`@Component`、`@State`、`@Link`、`@Provide/@Consume`。
- 列表：`List` + `LazyForEach`；分页/滑动：`Swiper`/`Tabs`。
- 导航：`Navigation` + `NavPathStack`，不要用旧 `router` 作为长期方案。
- 主题：`resources/base` + `resources/dark`。
- 防截屏：`window.setWindowPrivacyMode(true)` + `ohos.permission.PRIVACY_WINDOW`。
- 自动锁：`UIAbility.onBackground` / 页面生命周期；文件选择器返回时临时阻止误锁。
- 剪贴板：复制验证码后定时清理。

### 7.6 文件与备份

- Vault 存 `context.filesDir`，用临时文件 + rename 原子写。
- 导入：`DocumentViewPicker` 选择文件，读 URI。
- 导出：`DocumentViewPicker.save`。
- 自动备份：选择目录 → `fileShare.persistPermission` → 启动时 `activatePermission` → 写 `aegis-backup-yyyyMMdd-HHmmss.json` → 保留最近 N 份。
- `BackupExtensionAbility` 只用于系统备份/克隆/换机，不是应用内定时备份。

### 7.7 二维码 / 深链 / 分享

- Scan Kit：默认界面扫码、自定义界面扫码、图像识码、码图生成。
- 支持 `otpauth://totp|hotp|steam`、`motp://`、`yaotp://`、`otpauth-migration://offline?data=...`。
- `otpauth-migration` 是 protobuf；可用 protobufjs 或手写解码。
- `skills` 已注册 `otpauth` / `otpauth-migration`；在 `onCreate` / `onNewWant` 读取 `want.uri`。
- 分享接收：`ohos.want.action.sendData` + UTD 类型；用 Share Kit 的 `getSharedData` 解析。

---

## 8. 路线图

> 估算按 1 名熟悉 ArkTS + 密码学的开发者；不含 UI 设计、QA、上架审核、法务。  
> 单人约 **12-18 周**；两人并行约 **7-10 周**。MVP（M0-M2）约 **6-8 周**。

### M0：环境与构建验证（1-2 天）

**目标：** macOS 上能打开、编译、启动空页面。

任务：

- 安装 DevEco Studio 6.0+ / SDK API 20+。
- 打开工程，Sync，修复脚手架构建问题。
- 配置自动签名。
- 启动模拟器/真机，确认空页面显示。
- 填写 `docs/BUILD_ENV.md`。
- 初始化 Git，提交骨架。

**验收：** `check-env.sh` 通过；`build-debug.sh` 成功；应用可启动。

### M1：兼容性内核（2-3 周）

**目标：** 不依赖 UI，完成 Vault/JSON/加密/OTP 的兼容性。

任务：

1. Base32/Hex/Base64。
2. Vault/Entry/Group/OTP 数据模型。
3. JSON 解析/序列化，v1/v2/v3 迁移。
4. scrypt + AES-256-GCM + slots。
5. TOTP/HOTP/Steam/MOTP/Yandex。
6. Aegis 明文/加密备份导入。
7. 导出与 Android 语义兼容的备份。
8. 兼容性测试：`reference/` 三个 fixture + RFC 向量。

**验收：**

- `aegis_plain.json` 7 条全部导入。
- `aegis_encrypted.json`（密码 `test`）解密成功。
- `aegis_plain_grouped_v2.json` 分组迁移正确。
- 导出的备份能被 Android Aegis 重新导入。
- 固定时间戳下 OTP 与 Android 逐位一致。
- 长密码旧编码 fallback 通过。

### M2：UI MVP（2-3 周）

**目标：** 日常 2FA 使用闭环。

任务：

- 解锁页（密码）。
- 条目列表、搜索、排序、收藏、分组。
- 条目详情、复制验证码、倒计时、下一码。
- 添加/编辑条目（手动 secret、issuer、name、algo、digits、period/counter）。
- 设置页（主题、自动锁、防截屏、备份）。
- 空状态、错误状态、加载状态。
- 自动锁/前后台切换。

**验收：** 可完成“解锁 → 查看 → 复制 → 添加 → 编辑 → 锁定”的完整流程；无明文 secret 日志。

### M3：平台能力（1.5-2 周）

**目标：** 补齐关键原生体验。

任务：

- Scan Kit 扫码/相册识码/二维码生成。
- HUKS + UserAuthenticationKit 生物识别解锁。
- 图标加载（PNG/JPEG/SVG）、图标包、图标哈希。
- DocumentViewPicker 导入/导出。
- 自动备份目录 + 持久化权限 + 版本清理。
- 剪贴板清理、振动、通知（如需）。

**验收：** QR 导入、生物识别解锁、备份目录、防截屏、剪贴板清理可用；失败路径有回退。

### M4：导入器与系统集成（1.5-2 周）

**目标：** 扩大迁移覆盖面。

任务：

- Aegis 备份优先。
- Google Authenticator 迁移 QR（protobuf）。
- 2FAS、andOTP、Bitwarden、Ente、Proton、Stratum、Plain text 文件导入。
- Root 导入删除或降级为文件导入。
- `otpauth://` 深链、分享接收。
- `BackupExtensionAbility`（换机/OTA）。
- 服务卡片/快捷方式（可选）。

**验收：** 导入器矩阵通过；深链可拉起；分享图片/文本可处理；换机迁移演练成功。

### M5：加固与发布（1.5-2 周）

**目标：** 可发布。

任务：

- JSON/二维码/导入器 fuzz；恶意 scrypt 参数/超大图标防护。
- 安全评审：secret 零化、日志、剪贴板、防截屏、HUKS。
- 真机矩阵：手机/平板、API 18/20、深色模式、无相机/无生物识别。
- 性能：解锁耗时、列表滚动、大备份导入。
- AppGallery 上架材料、隐私政策、权限说明。
- GPLv3/品牌合规检查。

**验收：** 无 P0/P1 安全问题；目标设备通过；上架包签名正确。

---

## 9. 任务拆分（WBS）

| ID | 任务 | 依赖 | 估算 |
|---|---|---|---|
| M0-01 | macOS 安装 DevEco/SDK | — | 0.5d |
| M0-02 | 打开工程/Sync/修构建 | M0-01 | 1d |
| M0-03 | 自动签名/真机或模拟器启动 | M0-02 | 0.5d |
| M0-04 | 填写 BUILD_ENV / Git 初始提交 | M0-03 | 0.5d |
| M1-01 | Base32/Hex/Base64 | M0 | 1d |
| M1-02 | Vault/Entry/Group/OTP 模型 | M0 | 2d |
| M1-03 | JSON 解析 + v1/v2/v3 迁移 | M1-02 | 2d |
| M1-04 | scrypt + AES-GCM + slots | M1-02 | 3d |
| M1-05 | TOTP/HOTP/Steam/MOTP/Yandex | M1-02 | 3d |
| M1-06 | 备份导入/导出 | M1-03/04/05 | 3d |
| M1-07 | 兼容性 golden tests | M1-06 | 2d |
| M2-01 | 解锁页/密码流程 | M1 | 2d |
| M2-02 | 列表/搜索/排序/收藏/分组 | M2-01 | 4d |
| M2-03 | 条目详情/复制/倒计时 | M2-02 | 2d |
| M2-04 | 添加/编辑条目 | M2-02 | 3d |
| M2-05 | 设置/主题/自动锁/防截屏 | M2-01 | 2d |
| M2-06 | 空/错/加载状态 | M2-02 | 1d |
| M3-01 | Scan Kit 扫码/相册/生成 | M2 | 2d |
| M3-02 | HUKS + 生物识别 | M1/M2 | 3d |
| M3-03 | 图标加载/图标包 | M2 | 2d |
| M3-04 | 文件选择/自动备份 | M1/M2 | 3d |
| M3-05 | 剪贴板/振动/通知 | M2 | 1d |
| M4-01 | Google 迁移 QR | M3-01 | 2d |
| M4-02 | 文件型导入器 | M1 | 4d |
| M4-03 | 深链/分享接收 | M2 | 2d |
| M4-04 | BackupExtensionAbility | M1 | 2d |
| M4-05 | 服务卡片/快捷方式（可选） | M2 | 2d |
| M5-01 | fuzz/异常输入防护 | M1-M4 | 3d |
| M5-02 | 安全评审/修复 | M1-M4 | 3d |
| M5-03 | 设备矩阵/性能 | M2-M4 | 3d |
| M5-04 | 上架/合规 | M5-03 | 2d |

---

## 10. 测试策略

### 10.1 兼容性 golden corpus

必须保留并版本化：

- `reference/aegis_plain.json`（v1）
- `reference/aegis_encrypted.json`（密码 `test`）
- `reference/aegis_plain_grouped_v2.json`（v2 旧 group）
- 真实脱敏备份：含图标、分组、Unicode、note/favorite、备份密码、多密码槽、长密码、9/10 位、Steam/MOTP/Yandex。

### 10.2 OTP 测试

- RFC 4226 / RFC 6238 官方向量。
- 固定时间戳下与 Android 逐条比对。
- 每个算法 × digits 6/7/8 × period 30/60 × counter 0/1/大值。
- 时间边界：`period-1ms`、`period`、`period+1ms`。
- 时区切换、系统时间手动调整。

### 10.3 备份测试

- Android → Harmony → Android 往返。
- 明文/加密/备份密码/旧版/损坏 JSON。
- 大图标、多条目、Unicode、重复 UUID、缺失字段。
- scrypt 参数异常（过大 N/r/p）应拒绝而不是 OOM。
- 密码错误应快速失败且不泄露信息。

### 10.4 安全测试

- 日志中无 secret/验证码/密码。
- 防截屏在真机生效。
- 剪贴板定时清理。
- 生物识别失败回退密码。
- 备份文件权限、临时文件清理。
- 导入器 zip bomb/路径穿越/超大文件。

---

## 11. 风险登记

| 风险 | 概率 | 影响 | 应对 |
|---|---|---|---|
| 骨架在 macOS 首次构建失败 | 高 | 高 | M0 先修构建；不要先写功能 |
| `modelVersion`/SDK 版本不匹配 | 中 | 高 | 统一 DevEco 6.0+；必要时升级 IDE |
| scrypt 内存/耗时导致卡顿/OOM | 中 | 高 | TaskPool、64MB+、参数上限、错误提示 |
| 长密码旧编码兼容失败 | 中 | 中 | 实现 fallback；用老备份测试 |
| 生物识别槽无法迁移 | 高 | 中 | 备份导出剥离；密码回退；重新注册 |
| 自动备份持久化 URI 失效 | 中 | 中 | 启动时激活；失败提示重新选择目录 |
| Argon2/ASN.1 导入器缺失 | 高 | 中 | 先做文件型；Argon2 用 NAPI 或裁剪 |
| Root 导入无法等价 | 确定 | 中 | 产品降级为文件导入 |
| 快捷开关/Panic 无法等价 | 高 | 低-中 | 服务卡片/快捷方式/应用内触发 |
| GPLv3 合规 | 中 | 高 | 复用代码则 GPLv3；否则 clean-room |
| AppGallery 权限审核 | 中 | 中 | 最小权限；`FILE_ACCESS_PERSIST` 说明 |
| UI 工作量超预期 | 高 | 高 | 先 MVP，后增强；复用设计 token |

---

## 12. 安全与合规

- Aegis 原项目为 **GPLv3**；如果复用其代码/资源，衍生作品需遵守 GPLv3。若要闭源，必须 clean-room 重写并使用本文的格式契约。
- 不要提交签名文件：`*.p12`、`*.p7b`、`*.cer`、`*.keystore`、`local.properties` 已在 `.gitignore`。
- 不记录 secret、验证码、密码、master key。
- 不在 `Preferences` / `AppStorage` 中存明文 secret。
- 默认不申请 `INTERNET`；如果未来加 Push Kit/App Linking/在线图标，单独做隐私评审。
- 权限最小化：相机、生物识别、防截屏、文件持久化；不要加不必要的存储/通讯录/位置权限。
- 上架前准备隐私政策、权限使用说明、数据安全说明。

---

## 13. macOS 交接检查清单

接手后按顺序完成：

- [ ] 拷贝整个 `AegisHarmony` 到 macOS。
- [ ] 安装 DevEco Studio 6.0.0+ 和 HarmonyOS SDK API 20+。
- [ ] 确认 Node/JDK 使用工具链自带版本。
- [ ] 运行 `bash scripts/check-env.sh`，确保通过。
- [ ] DevEco 打开工程，Hvigor Sync 成功。
- [ ] 配置自动签名。
- [ ] `hvigorw assembleHap` 成功。
- [ ] 真机/模拟器启动空页面。
- [ ] 填写 `docs/BUILD_ENV.md`。
- [ ] 初始化 Git 并提交骨架。
- [ ] 修复 M0 发现的所有构建/语法问题。
- [ ] 再开始 M1，不要跳过兼容性内核。
- [ ] 把 `reference/` 三份 fixture 加入测试。
- [ ] 建立 CI（可选）：`check-env.sh` + `build-debug.sh`。

---

## 14. 待决策问题

这些问题会影响范围/成本，macOS 接手后需要产品/负责人确认：

1. **最终 bundleName**：已定为 `org.beemdevelopment.aegis.hm`（移植版后缀，与上游 Android Aegis 隔离，避免同机冲突与误卸载）。注意：公开发布到 AppGallery 时该域名属上游作者，可能需换成自有域名。
2. **最低 API**：坚持 API 18+（推荐），还是要支持 API 12/17（需要 NAPI scrypt）？
3. **Root 导入**：确认可以删除/降级？
4. **快捷开关/Panic**：确认可以改为服务卡片/快捷方式/应用内触发？
5. **备份双向兼容**：是否要求鸿蒙导出的备份必须能被 Android 重新导入？（推荐是）
6. **字节级一致**：是否要求？建议明确“不要求”。
7. **生物识别**：接受鸿蒙端重新录入吗？
8. **迁移路径**：只做 JSON 导入，还是必须做 `BackupExtensionAbility` 换机迁移？
9. **目标设备**：手机/平板/PC/穿戴？
10. **推送**：是否真的需要？Aegis 当前无推送。
11. **网络**：是否保持完全离线？如果加在线图标/时间同步，需要隐私评审。
12. **GPLv3/品牌**：是否允许 GPLv3 分发？是否使用 Aegis 名称/图标？
13. **本地化**：保留哪些语言？
14. **上架**：AppGallery 还是企业分发？影响签名、权限审核、Push/App Links。

---

## 15. 参考资料

### 工程内

- `docs/COMPATIBILITY.md`：备份格式与 2FA 兼容性契约
- `docs/ENVIRONMENT.md`：环境配置（含 Linux）
- `docs/BUILD_ENV.md`：构建环境记录模板
- `reference/vault.md`：上游 Vault 格式
- `reference/aegis_plain.json`
- `reference/aegis_encrypted.json`（密码 `test`）
- `reference/aegis_plain_grouped_v2.json`
- `AGENTS.md`：接手 Agent 操作规则

### 上游 Android 关键源码

在 Android 参考仓库中（路径以你自己的克隆位置为准）：

```text
app/src/main/java/com/beemdevelopment/aegis/vault/VaultFile.java
app/src/main/java/com/beemdevelopment/aegis/vault/Vault.java
app/src/main/java/com/beemdevelopment/aegis/vault/VaultEntry.java
app/src/main/java/com/beemdevelopment/aegis/vault/slots/Slot.java
app/src/main/java/com/beemdevelopment/aegis/vault/slots/PasswordSlot.java
app/src/main/java/com/beemdevelopment/aegis/crypto/CryptoUtils.java
app/src/main/java/com/beemdevelopment/aegis/crypto/bc/SCrypt.java
app/src/main/java/com/beemdevelopment/aegis/otp/OtpInfo.java
app/src/main/java/com/beemdevelopment/aegis/otp/TotpInfo.java
app/src/main/java/com/beemdevelopment/aegis/otp/HotpInfo.java
app/src/main/java/com/beemdevelopment/aegis/crypto/otp/OTP.java
app/src/main/java/com/beemdevelopment/aegis/crypto/otp/HOTP.java
app/src/main/java/com/beemdevelopment/aegis/crypto/otp/TOTP.java
app/src/main/java/com/beemdevelopment/aegis/crypto/otp/MOTP.java
app/src/main/java/com/beemdevelopment/aegis/crypto/otp/YAOTP.java
app/src/main/java/com/beemdevelopment/aegis/helpers/BiometricSlotInitializer.java
```

### HarmonyOS 官方文档

- Crypto Architecture Kit / `@ohos.security.cryptoFramework`
- Universal Keystore Kit（HUKS）
- User Authentication Kit
- Scan Kit
- Core File Kit（DocumentViewPicker / fileShare）
- Notification Kit
- BackupExtensionAbility
- ArkUI / ArkTS
- AppGallery Connect 签名与上架

---

## 16. 一句话交接

**先让 macOS 上的 DevEco Studio 把这个骨架编译并跑起来；然后用 `docs/COMPATIBILITY.md` 作为契约，先做 Vault/OTP/备份兼容内核，再做 UI 和系统能力。不要先写 UI，不要先做导入器，不要在没有 golden test 的情况下改加密/OTP。**
