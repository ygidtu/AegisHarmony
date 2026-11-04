<div align="center">

<img src="brand/dist/app-icon-1024.png" width="128" alt="Aegis for HarmonyOS" />

# Aegis for HarmonyOS

**把 Aegis Authenticator 搬到 HarmonyOS NEXT 上 —— 只为两件事：原样吃下它的备份格式，把「生物学验证」这条链路在鸿蒙上真跑通。**

[![Platform](https://img.shields.io/badge/platform-HarmonyOS%20NEXT-146C94)](https://www.harmonyos.com/)
[![ArkTS](https://img.shields.io/badge/ArkTS-API%2018%2B-0E1F2B)](https://developer.huawei.com/consumer/cn/)
[![Aegis backup](https://img.shields.io/badge/Aegis%20backup-v1%20%2F%20v2%20%2F%20encrypted-48D2BE)](#兼容性契约)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![AI generated](https://img.shields.io/badge/code-100%25%20AI%20generated-8A6FD1)](#ai-参与声明)
[![Status](https://img.shields.io/badge/status-%E8%87%AA%E7%94%A8%20%C2%B7%20WIP-orange)](#已知限制)

</div>

---

> [!NOTE]
> **这是一个纯自用项目，也是一个纯 AI 生成的项目。**
>
> 没有人写业务代码，也没有人打算把它上架应用商店。它存在的理由是：作者想验证「用 AI 把一个有明确契约（Aegis 备份格式）和一个有真实硬件依赖（生物识别 / HUKS）的原生应用，从零写到能在真机上跑」这件事到底能不能成。
>
> 因此：**不承诺稳定性、不承诺跟进上游、不接受功能请求**。想要成熟产品请看 [上游 Android 版 Aegis](https://github.com/beemdevelopment/Aegis)。

## 为什么有这个项目

上游 [Aegis Authenticator](https://github.com/beemdevelopment/Aegis) 是 Android 上最好的开源 2FA 客户端之一，而它的价值有一半压在**备份格式**上：Aegis 导出的加密 `.json` 是很多人的救命文件，换平台时这个文件能不能被原样读回来，决定了你敢不敢换。

鸿蒙上没有这样的客户端。所以这个项目从第一天起只盯两个目标：

1. **备份格式的绝对兼容** —— 明文 v1 / v2（含旧 `group` 字段）、密码加密（scrypt + AES-256-GCM，含 `header.slots` / `params` 布局），以及能导出回 Android 直接导入的文件。字段名、编码、UUID 语义一律不动，宁可难看也不"优化"。
2. **生物学验证落地** —— 用 HarmonyOS 的 HUKS 密钥库 + UserAuthenticationKit，把 masterKey 用人脸/指纹包裹成 `biometric` slot，做到"刷脸直接开库、指纹失败还能退主密码"。这条链路在 Android 上是 Keystore + BiometricPrompt，在鸿蒙上没有一一对应物，得自己重新设计。

顺带，它也是一个 **AI 编码能力的靶场**：一个真实规模（约 9k 行 ArkTS）、有硬契约、有硬件依赖、有 UI 细节（手势冲突、深浅色、国际化格式化符）的项目，比刷算法题更能暴露模型的真实水平。

## 功能

### 备份与兼容

| 能力 | 说明 |
|---|---|
| 导入明文备份 | Aegis `version: 1` 明文导出，含 `entries` / `groups` / `icons` |
| 导入加密备份 | 密码槽（scrypt + AES-256-GCM），自动识别加密文件 |
| content v2 / 旧格式 | 旧 `group` 字段迁移到 `groups`，保留原始 `sourceVersion` |
| 导出明文 | 生成 Android Aegis 可直接导入的 `.json` |
| 导出加密 | **备份密码留空 = 沿用主密码**（直接复用磁盘密文，不重新派生） |
| 自动备份 | 内容变更即触发（2s 防抖 + 明文指纹判重，库没变不重复写） |
| 备份目标可选 | 应用私有目录（卸载即删）／自选公共文件夹（持久化授权，重启后重新激活） |
| 版本策略 | 时间戳多份滚动（`aegis-YYYYMMDD-HHmmss.json`）／固定文件名覆盖 |
| 自带校验 | "检测可写"自检探针（路径优先 / URI 兜底两路探测） |

### 验证码

TOTP（SHA1/SHA256/SHA512，可调位数与周期）、HOTP（含计数器自动推进）、Steam（5 位字母数字）、MOTP（PIN + 10s）、Yandex（PIN + 30s）。倒计时进入最后 5 秒时，验证码与秒数一起变红。

### 安全

- 保管库以主密码加密落盘（scrypt 派生 + AES-256-GCM），密钥缓冲区用后清零。
- **生物学验证解锁**：masterKey 由 HUKS 密钥（`UserAuthenticationKit` 授权）包裹后存入 `biometric` slot；槽位失效自动清理并回退密码。
- **隐私窗口**：`setWindowPrivacyMode(true)`，截图与任务卡一律打码。
- **自动锁定**：退到后台超过阈值即锁（阈值可选），`preferences` 持久化。
- **零网络**：`module.json5` 里没有 `ohos.permission.INTERNET`。应用无法联网，这是刻意设计。

### 输入与组织

- **扫码添加**：Scan Kit 系统扫码 UI → `otpauth://` 解析（TOTP/HOTP/Steam/MOTP）。
- **迁移二维码**：`otpauth-migration://`（Google Authenticator 导出）protobuf 解析，一次多条、按类型映射算法与位数。
- **深链**：`otpauth://` 由 `EntryAbility` 收下，解锁态自动入库，锁定态提示解锁后添加。
- 手动添加（七类参数 + 试算 + 随机密钥）、条目详情编辑（名称/发行方/备注/分组/密钥与 OTP 参数）。
- 搜索、排序（默认/名称/分组/自定义）、分组快捷筛选、分组管理。
- **长按拖动自定义排序** + 批量分组/删除（长按即进入自定义模式，同一条目行只挂一个长按手势）。
- 深浅色跟随系统／强制、简体中文／English 切换。

## 与上游 Aegis 的关系

|  | Android Aegis | 本项目 |
|---|---|---|
| 定位 | 完整产品 | **兼容层 + 自用客户端** |
| 备份格式 | 定义者 | 跟随者，不做任何扩展 |
| 生物识别 | Keystore + BiometricPrompt | HUKS + UserAuthenticationKit，需自有 slot 设计 |
| 图标包 / 主题 | 支持 | **不支持** |
| 密码条目 | 支持 | 只做 OTP 条目 |
| 浏览器扩展 / Wear | 有生态 | 无 |
| 网络 / 云同步 | 无 | 无（也不打算有） |

上游 Aegis 采用 **GPLv3**。本项目同为 GPLv3；`core/` 按格式文档与公开测试向量重写，未逐行移植 Java 代码。

## 兼容性契约

契约细节见 [`docs/COMPATIBILITY.md`](docs/COMPATIBILITY.md)，格式原文见 [`reference/vault.md`](reference/vault.md)。核心约束只有一句：**字段名、编码、UUID 语义、数组顺序，一个都不许动。**

`core/` 是纯逻辑层，不 import 任何 ArkUI / UIAbility / app context，因此可以脱离设备做交叉验证：

```text
core/
├── encoding/   Base32 / Base64 / Hex
├── crypto/     scrypt 派生、AES-256-GCM、slot 读写、改主密码
├── model/      VaultEntry / VaultGroup / Slot / CryptParams
├── otp/        totp / hotp / steam / motp / yandex
├── backup/     parse（含 v2 迁移）/ serialize
├── uri/        otpauth:// 与 otpauth-migration://
└── util/       uuid / bytes / 时间
```

测试样本来自上游公开测试资源（`reference/`，加密样本密码为 `test`，非真实用户数据）：

| 文件 | 覆盖点 |
|---|---|
| `aegis_plain.json` | 明文 content v1 |
| `aegis_plain_grouped_v2.json` | content v2 + 旧 `group` 字段迁移 |
| `aegis_encrypted.json` | 密码槽解密（scrypt + AES-GCM） |

Hypium 用例在 `entry/src/ohosTest/`，含导入/导出往返（`export_plain_roundtrip`、`export_encrypted_roundtrip`）。

## 构建

需要 **DevEco Studio 6.0.0 Release 或更新**（内含 HarmonyOS SDK API 20+）。工程 `compatibleSdkVersion` 锁在 **API 18（5.1.0）**。

```bash
# 1) 检查工具链（hvigorw / ohpm / hdc / node 版本）
bash scripts/check-env.sh

# 2) 编译 debug HAP（脚本自动解析 DEVECO_SDK_HOME 与 DevEco 自带工具链）
bash scripts/build-debug.sh
#    产物：entry/build/default/outputs/default/entry-default-unsigned.hap

# 3) 签名后安装（在 DevEco 里自动签名，或自备 AGC 证书）
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

手动构建时必须让 `DEVECO_SDK_HOME` 指向 `<DevEco>/Contents/sdk`，**不是** `.../sdk/default`，否则 hvigor 报 `Cannot find the corresponding SDK version`。

**本仓库不含任何签名材料。** `build-profile.json5` 里没有 `signingConfigs`（证书绝对路径与口令属于本机材料），`*.p12` / `*.p7b` / `*.cer` / `signing/` 全部在 `.gitignore` 内。因此 CLI 只能产出 unsigned HAP；要装真机，请在 DevEco Studio 里点一次 `File → Project Structure → Signing Configs → Automatically generate signature`，让 IDE 把配置写回本地（**不要把这次改动提交**）。

更多环境细节见 [`docs/ENVIRONMENT.md`](docs/ENVIRONMENT.md) 与 [`docs/BUILD_ENV.md`](docs/BUILD_ENV.md)。

## 项目结构

```text
AegisHarmony/
├── AppScope/                 应用级配置与图标
├── entry/src/main/ets/
│   ├── entryability/         EntryAbility（深链、隐私窗口、locale/theme 注入）
│   ├── pages/                首页 / 添加 / 详情 / 设置 / 备份设置 / 分组
│   ├── vault/                VaultStore、BioAuth、AppLock、AutoBackup、FileIO
│   └── core/                 纯逻辑内核（无 UI 依赖）
├── entry/src/ohosTest/       Hypium 测试
├── brand/                    标志规范、生成脚本与成品（mark.json 为唯一几何来源）
├── docs/                     交接、兼容性、环境、设计文档
├── reference/                上游格式文档与公开测试备份
├── scripts/                  check-env.sh / build-debug.sh
└── tools/                    Node 侧兼容性探针
```

## 已知限制

- **未上架、未做 AGC 正式签名**，只在作者自己的 Mate 80 上跑过。
- Hypium 全套用例**尚未在真机跑完**（编译通过，断言待补跑）。
- 不支持密码条目、图标包、浏览器扩展。
- 只处理 OTP 条目；Aegis 的 `note` / `favorite` 字段会读写，但 UI 上未完全展开。
- `compatibleSdkVersion = 18` 是 scrypt 走纯 ArkTS 实现的取舍；再往下降需要 NAPI。
- 公共目录自动备份的**用户侧长周期验证**（重启、撤销授权、拔出存储卡）还没做完。

## AI 参与声明

- **全部代码、文档、标志、README 由 AI 生成**（Claude / DeepSeek 系列模型，经 WorkBuddy 与 Codebuddy 会话驱动）。
- 人类只做三件事：给方向、在真机上验收、在 AI 走偏时拍回来。
- 已知 AI 翻车现场（保留在 git 历史里，供后来者参考）：
  - `@Styles` / `@Extend` 不能跨文件、不能带参数 → 只能用 `AttributeModifier`，且**不能**从 `@kit.ArkUI` import。
  - `$r()` 返回 `Resource`，不能拼接、没有 `.length`；占位符 `%s` 只接字符串，**数字必须用 `%d`**，否则整个值被吞成空。
  - `LongPressGesture` 与 `ForEach(...).onMove` 抢同一个手势 → 同一条目行只能挂一个，按模式二分发。
  - 隐私窗口开启后 `snapshot_display` 抓到全黑，视觉验收只能靠 `uitest dumpLayout` 读节点色值。

## 免责与许可

本项目与 BeemDevelopment 及 Aegis 项目**无隶属关系**，"Aegis" 名称仅用于说明兼容对象。代码以 **GPLv3** 发布（见 [LICENSE](LICENSE)）。2FA 客户端属于安全敏感软件：**自用可以，给别人用请自行审计**。
