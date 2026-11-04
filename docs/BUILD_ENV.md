# Build Environment Record

首次在 macOS 上成功构建后，请填写本表，后续问题排查以此为准。

| 项目 | 值 |
|---|---|
| 记录日期 | 2026-11-02 |
| macOS 版本 | 15.7.9 |
| CPU / 架构 | Apple Silicon（arm64） |
| DevEco Studio 版本 | 26.0.0 |
| HarmonyOS SDK 版本 | 26.0.0.105（API 26 / HarmonyOS 6.0.0 工具链） |
| compileSdkVersion | 26 |
| targetSdkVersion | 6.0.0(20) → API 20 |
| compatibleSdkVersion | 5.1.0(18) → API 18 |
| Hvigor 版本 | 6.26.9 |
| ohpm 版本 | 26.0.0.630 |
| Node.js 版本 | v24.14.1（DevEco 自带，位于 `DevEco-Studio.app/Contents/tools/node`） |
| JDK 版本 | DevEco 自带（hvigor 启动依赖） |
| 设备/模拟器 | 本机未连接设备/模拟器（测试需在 DevEco 内启动模拟器后运行） |
| 设备 API 版本 | — |
| 签名方式 | 未配置（仅生成 unsigned HAP；真机安装需 DevEco 自动签名或 AGC 手动签名） |
| 构建命令 | 见 `scripts/build-debug.sh`（自动设置 `DEVECO_SDK_HOME` 与 DevEco 自带工具链） |
| 构建结果 | ✅ 成功：`entry-default-unsigned.hap` 与 `entry-ohosTest-unsigned.hap` 均生成，无 ArkTS 编译错误 |
| 产物路径 | `entry/build/default/outputs/default/entry-default-unsigned.hap`、`entry/build/default/outputs/ohosTest/entry-ohosTest-unsigned.hap` |
| 备注 | CLI 构建必须把 `DEVECO_SDK_HOME` 指向 `<DevEco>/Contents/sdk`（**不是** `.../sdk/default`，否则报 `Cannot find the corresponding SDK version`）。脚本已自动处理。 |

## 关键经验（踩坑记录）

1. **`DEVECO_SDK_HOME` 必须指向 `<DevEco>/Contents/sdk`**。
   - 错误值：`/Applications/DevEco-Studio.app/Contents/sdk/default` → 报 `Cannot find the corresponding SDK version`。
   - 正确值：`/Applications/DevEco-Studio.app/Contents/sdk`（hvigor 以此为根，内部 `default/openharmony`、`default/hms` 为版本目录）。
2. **优先使用 DevEco 自带 node / ohpm / hvigorw**，不要依赖系统 PATH（系统可能装了不兼容的 Node 26 / JDK 25）。
3. **`hvigorw` 不在系统 PATH**，CLI 用其绝对路径：`/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw`。
4. **构建 `entry@ohosTest`**（Hypium 测试包）：`hvigorw assembleHap -p module=entry@ohosTest -p product=default`。
5. **运行 Hypium 测试**需要模拟器或真机在线（`hdc list targets` 非空）。本机未连接，故只验证了编译/打包，未执行测试断言。

## 当前状态（截至 2026-11-02）

- M0（macOS 脚手架构建）：✅ 完成。
- M1（兼容性内核）：✅ 完成并编译通过。`entry/src/main/ets/core/` 已落地：encoding（Base32/Hex/Base64）、model、crypto（scrypt + AES-256-GCM + slot 解密 + 旧编码 fallback）、otp（TOTP/HOTP/Steam/MOTP/Yandex）、backup（parse/serialize/migrate）。
- Hypium 测试 `entry/src/ohosTest/ets/test/Core.test.ets` 覆盖 RFC 4226/6238、Steam/MOTP/Yandex Android 向量、scrypt RFC 7914、加密 fixture 解密（密码 `test`）、v1/v2 迁移、MD5 修正、10 位溢出、exportable 槽剥离、旧编码 fallback。
- 应用图标已改为**浅色背景**（`app_icon.png` / `startIcon.png`，深蓝盾牌 + 青色对勾）。
- 待办：UI MVP、设备能力（Scan Kit / HUKS / 文件选择器）、在模拟器上跑通 Hypium 断言、真机/AGC 签名。
