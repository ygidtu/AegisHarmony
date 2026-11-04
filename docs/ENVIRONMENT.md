# Aegis HarmonyOS 开发环境配置

> macOS 交接请先读 [`MACOS_HANDOFF.md`](MACOS_HANDOFF.md)。本文偏环境安装细节，交接文档包含项目总览、路线图、验收标准和任务拆分。
>
> 当前工程在 Linux 上创建，**尚未经过 HarmonyOS 工具链编译**。macOS 上先完成 M0 构建验证，再开始业务功能。

## 1. 结论先说

当前机器是 **Linux**，只安装了 Node.js 26 和 JDK 25，**没有 DevEco Studio、HarmonyOS SDK、ohpm、hvigorw、hdc**，所以现在不能直接编译这个工程。

推荐配置：

| 场景 | 推荐环境 |
|---|---|
| 日常开发、UI 预览、模拟器、调试 | Windows 10/11 64 位或 macOS 上的 **DevEco Studio 6.0.0 Release 或更新版本** |
| 当前 Linux 服务器 / CI | **Command Line Tools for HarmonyOS（Linux 版）**，用 `hvigorw` 命令行构建 |
| 目标 SDK | **HarmonyOS 6.0.0(20) SDK** 或更新；工程最低兼容 **5.1.0(18)** |
| JDK | 6.0/6.1 工具链推荐 **JDK 17**；26.0.0 工具链推荐 **JDK 21**。不要用当前系统的 JDK 25 |
| Node.js | 使用工具链自带 Node（6.1.x 为 18.20.1，26.0.0 为 24.14.1）。不要用当前系统的 Node 26 |
| 内存/磁盘 | 16 GB RAM 以上，100 GB 可用磁盘 |

> DevEco Studio IDE 官方只支持 Windows 和 macOS。Linux 可以用 Command Line Tools / DevEco CLI 做命令行构建，但没有完整 IDE 和 UI 预览。若要在当前机器上开发 UI，建议远程连接 Windows/macOS 开发机，或把工程放到 Windows/macOS 上打开。

## 2. 安装 DevEco Studio（Windows/macOS）

1. 打开华为开发者联盟下载中心，登录华为账号，下载 **DevEco Studio 6.0.0 Release 或更新版本**。
2. 安装时勾选 DevEco Studio；SDK、Node.js、Hvigor、OHPM、模拟器会随 IDE 一起安装，不需要单独下载 HarmonyOS SDK。
3. 首次启动选择 **Do not import settings**。
4. 进入 `File > Settings > SDK`（macOS 为 `DevEco Studio > Preferences/Settings > SDK`），确认已安装：
   - HarmonyOS SDK **API 20（6.0.0）或更高**
   - 对应的 Toolchains、Previewer、Emulator（如需要）
5. 打开 `Help > Diagnostic Tools > Diagnose Development Environment`，确保诊断通过。
6. 可选：`File > Settings > Appearance & Behavior > System Settings > Language` 切换简体中文。

首次下载 SDK、创建模拟器、拉取依赖都需要网络；国内网络建议配置华为镜像/代理。

## 3. 安装 Command Line Tools（Linux / CI）

适用于当前 Linux 服务器。步骤：

1. 从华为开发者联盟下载 **Command Line Tools for HarmonyOS（Linux）**。
2. 解压。假设解压后目录为：

```text
/opt/command-line-tools/
  bin/
  sdk/
  tool/node/
```

3. 配置环境变量（写入 `~/.zshrc` 或 `~/.bashrc`）：

```bash
export COMMANDLINE_TOOL_DIR=/opt/command-line-tools
export DEVECO_SDK_HOME=$COMMANDLINE_TOOL_DIR/sdk
export OHOS_SDK_HOME=$DEVECO_SDK_HOME/default/openharmony
export NODE_HOME=$COMMANDLINE_TOOL_DIR/tool/node
export JAVA_HOME=/opt/jdk-17.0.6_linux-x64_bin

export PATH=$COMMANDLINE_TOOL_DIR/bin:$PATH
export PATH=$NODE_HOME/bin:$PATH
export PATH=$JAVA_HOME/bin:$PATH
export PATH=$OHOS_SDK_HOME/toolchains:$PATH
```

4. 验证：

```bash
java -version        # 17 或 21
node -v              # 使用工具链自带的 18/24，不要用系统 Node 26
ohpm -v
hvigorw -v
hdc version
```

5. 配置 ohpm / npm 镜像（国内网络建议）：

```bash
ohpm config set registry https://ohpm.openharmony.cn/ohpm/
npm config set registry https://repo.huaweicloud.com/repository/npm/
npm config set "@ohos:registry" https://repo.harmonyos.com/npm/
```

> 如果 `hvigorw` 报 `Unable to find 'DEVECO_SDK_HOME'`，确认 `DEVECO_SDK_HOME` 指向 Command Line Tools 下的 `sdk` 目录，而不是工程目录。

## 4. 工程 SDK 配置说明

本工程 `build-profile.json5` 的关键配置：

```json5
"compatibleSdkVersion": "5.1.0(18)",
"targetSdkVersion": "6.0.0(20)",
"runtimeOS": "HarmonyOS"
```

含义：

- `compatibleSdkVersion = 5.1.0(18)`：最低运行到 API 18。API 18 才有原生 `ScryptSpec`，这是 Aegis 加密备份兼容的关键。
- `targetSdkVersion = 6.0.0(20)`：按 API 20 的行为运行。
- `compileSdkVersion` 不显式配置，使用 DevEco Studio 自带 SDK；因此建议 DevEco Studio 6.0.0+。
- 如果团队必须支持 API <18，需要把最低版本降到 12/17，并用 C++ NAPI 自带 scrypt；这会增加成本，不建议作为第一版目标。

如果安装的是 DevEco Studio 5.x，工程里的 `modelVersion: "6.0.0"` 可能打不开。两种选择：

1. 升级到 DevEco Studio 6.0.0+（推荐）；
2. 把 `hvigor/hvigor-config.json5` 和根 `oh-package.json5` 的 `modelVersion` 改为 `5.0.0`，并把 `targetSdkVersion` 降到对应 SDK 版本。但这样无法使用 API 18+ 的部分能力。

## 5. 打开、同步、构建

### DevEco Studio

1. `File > Open`，选择本工程根目录。
2. 等待 Hvigor sync 完成；如果提示 SDK 缺失，按提示安装 API 20+。
3. `File > Project Structure > Signing Configs`：
   - 调试：勾选 **Automatically generate signature**，登录华为账号，连接设备；
   - 发布：配置 AGC 的 `.p12`、`.cer`、`.p7b`。
4. 选择设备/模拟器，点击 Run。

### 命令行（Linux/CI）

```bash
cd ~/projects/AegisHarmony
ohpm install
ohpm install entry
hvigorw clean --no-daemon
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

产物通常位于：

```text
entry/build/default/outputs/default/entry-default-signed.hap
```

如果未配置签名，会生成 unsigned HAP；unsigned 包不能直接安装到真机。

安装到设备：

```bash
hdc list targets
hdc file send entry/build/default/outputs/default/entry-default-signed.hap /data/local/tmp/
hdc shell bm install -p /data/local/tmp/entry-default-signed.hap
hdc shell aa start -a EntryAbility -b org.beemdevelopment.aegis.hm
```

## 6. 真机/模拟器准备

### 真机

1. 设备升级到 HarmonyOS 6.0 或更新（至少 API 18）。
2. 设置 > 关于本机，连续点击版本号开启开发者模式。
3. 设置 > 系统和更新 > 开发人员选项，打开 USB 调试。
4. USB 连接电脑，执行 `hdc list targets`，确认设备已授权。

### 模拟器

- DevEco Studio 6.0+ 自带模拟器管理器；选择 Phone/Tablet，API 20+ 镜像。
- Linux 命令行工具从 26.0.0 起支持模拟器；较早版本以真机为主。

## 7. 本工程的环境自检

```bash
cd ~/projects/AegisHarmony
bash scripts/check-env.sh
```

脚本会检查 `node`、`java`、`ohpm`、`hvigorw`、`hdc`、`DEVECO_SDK_HOME` 和工程关键文件。

## 8. 常见问题

### Q1：能不能直接用当前 Linux 机器的 Node 26 / JDK 25？

不建议。HarmonyOS 工具链对 Node/JDK 有配套版本要求：

- DevEco Studio 6.1.x / Command Line Tools 6.1.x：Node 18.20.1，JDK 17；
- DevEco Studio 26.0.0：Node 24.14.1，JDK 21。

请使用工具链自带的 Node，并把 `JAVA_HOME` 指到 JDK 17/21。混用系统 Node 26/JDK 25 容易出现 `hvigorw` 启动失败、依赖安装失败或签名工具异常。

### Q2：Linux 上没有 DevEco Studio，怎么开发 UI？

三种方案：

1. 在 Windows/macOS 开发机上装 DevEco Studio，工程放共享目录/Git；
2. 当前 Linux 只做命令行构建和 CI，UI 在开发机预览；
3. 使用 DevEco CLI（Linux 支持）做工程创建/构建/验证，但没有完整 IDE 预览体验。

### Q3：为什么工程没有 `INTERNET` 权限？

Aegis 当前是完全离线的 2FA 应用，Android 清单里没有 `INTERNET`。鸿蒙工程也刻意不申请网络权限。后续如果接入 Push Kit、App Linking 域名校验或在线图标，再单独加 `ohos.permission.INTERNET` 并做隐私合规。

### Q4：为什么最低 API 是 18，不是 12？

Aegis 备份加密使用 scrypt。HarmonyOS 的 `Crypto Architecture Kit` 从 **API 18** 才提供 `ScryptSpec`。API 12/17 需要 NAPI 自带 scrypt，成本和风险更高。

### Q5：bundleName 可以直接用 `com.beemdevelopment.aegis` 吗？

不可以。实际教训：鸿蒙版曾与 Android 上游共用 `com.beemdevelopment.aegis`，在同机（卓易兼容层）与用户正在使用的 Android Aegis 冲突——安装/卸载/签名互相干扰，且曾导致误卸载用户数据。现用 `org.beemdevelopment.aegis.hm`（移植版后缀，与上游完全隔离）。正式上架前仍需确认 AppGallery 无冲突，并注意 `beemdevelopment` 属上游作者域名，公开分发可能需域名所有权证明。
