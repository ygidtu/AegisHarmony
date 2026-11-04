#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# ---------------------------------------------------------------------------
# 0) HarmonyOS 工具链解析
#    CLI 构建必须设置 DEVECO_SDK_HOME 且指向 <bundle>/Contents/sdk
#    （不是 .../sdk/default，否则 hvigor 报 “Cannot find the corresponding SDK version”）。
#    同时优先使用 DevEco 自带的 node / ohpm / hvigorw，避免系统 Node/ohpm 版本错配。
# ---------------------------------------------------------------------------
DEVECO_BUNDLE="${DEVECO_STUDIO_BUNDLE:-/Applications/DevEco-Studio.app}"

if [ -z "${DEVECO_SDK_HOME:-}" ]; then
  if [ -d "$DEVECO_BUNDLE/Contents/sdk" ]; then
    export DEVECO_SDK_HOME="$DEVECO_BUNDLE/Contents/sdk"
  fi
fi

if [ -n "${DEVECO_SDK_HOME:-}" ]; then
  echo "[env] DEVECO_SDK_HOME=$DEVECO_SDK_HOME"
else
  echo "[warn] DEVECO_SDK_HOME 未设置且未找到 DevEco bundle，将依赖系统环境。" >&2
fi

# 优先使用 DevEco 自带工具链（若不在 PATH 中）
use_bundled() {
  local bin_dir="$1"
  if [ -d "$bin_dir" ]; then
    case ":$PATH:" in
      *":$bin_dir:"*) ;;
      *) export PATH="$bin_dir:$PATH" ;;
    esac
  fi
}
use_bundled "$DEVECO_BUNDLE/Contents/tools/hvigor/bin"
use_bundled "$DEVECO_BUNDLE/Contents/tools/ohpm/bin"
use_bundled "$DEVECO_BUNDLE/Contents/tools/node/bin"

# 解析 hvigorw / ohpm 绝对路径（PATH 中找不到时回退到 bundle）
HVIGORW="$(command -v hvigorw || true)"
if [ -z "$HVIGORW" ]; then
  if [ -x "$DEVECO_BUNDLE/Contents/tools/hvigor/bin/hvigorw" ]; then
    HVIGORW="$DEVECO_BUNDLE/Contents/tools/hvigor/bin/hvigorw"
  fi
fi
OHPM="$(command -v ohpm || true)"
if [ -z "$OHPM" ]; then
  if [ -x "$DEVECO_BUNDLE/Contents/tools/ohpm/bin/ohpm" ]; then
    OHPM="$DEVECO_BUNDLE/Contents/tools/ohpm/bin/ohpm"
  fi
fi

if [ -z "${HVIGORW:-}" ]; then
  echo "hvigorw 未找到。请安装 DevEco Studio / Command Line Tools，见 docs/ENVIRONMENT.md。" >&2
  exit 1
fi

echo "== 工具链 =="
echo "  hvigorw: ${HVIGORW}"
echo "  ohpm:    ${OHPM:-<未找到，构建可能失败>}"

# ---------------------------------------------------------------------------
# 1) 依赖安装
# ---------------------------------------------------------------------------
if [ -n "${OHPM:-}" ]; then
  echo "== ohpm install =="
  "$OHPM" install
  "$OHPM" install entry
fi

# ---------------------------------------------------------------------------
# 2) 构建 default（主应用 HAP）与 ohosTest（Hypium 测试 HAP）
# ---------------------------------------------------------------------------
echo "== assembleHap entry (default) =="
"$HVIGORW" assembleHap -p module=entry -p product=default --no-daemon

echo "== assembleHap entry@ohosTest =="
"$HVIGORW" assembleHap -p module=entry@ohosTest -p product=default --no-daemon

echo
echo "构建完成。"
echo "  主应用: $ROOT/entry/build/default/outputs/default/entry-default-unsigned.hap"
echo "  测试包: $ROOT/entry/build/default/outputs/ohosTest/entry-ohosTest-unsigned.hap"
echo "未配置签名时只生成 unsigned HAP，不能直接安装到真机；可在 DevEco 内启动模拟器后运行测试。"
echo
echo "运行 Hypium 测试（需模拟器/真机已连接）："
echo "  hdc list targets        # 确认设备在线"
echo "  在 DevEco 中对 entry@ohosTest 选择 Run > Test，或 'hvigorw test -p module=entry@ohosTest'"
