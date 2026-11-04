#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0

say() { printf '%s\n' "$*"; }
ok() { printf '  [OK]   %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
bad() { printf '  [FAIL] %s\n' "$*"; FAIL=1; }

check_cmd() {
  local name="$1"
  if command -v "$name" >/dev/null 2>&1; then
    ok "$name -> $(command -v "$name")"
    return 0
  fi
  bad "$name 未找到"
  return 1
}

say "Aegis HarmonyOS 环境检查"
say "工程目录: $ROOT"
say ""

say "1) 基础命令"
check_cmd node || true
check_cmd npm || true
check_cmd java || true
check_cmd ohpm || true
check_cmd hvigorw || true
check_cmd hdc || true

say ""
say "2) 版本"
if command -v node >/dev/null 2>&1; then
  NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo unknown)"
  say "  Node: $(node -v 2>/dev/null)"
  case "$NODE_MAJOR" in
    18|20|22|24) ok "Node 主版本 $NODE_MAJOR 在可用范围内" ;;
    *) warn "Node 主版本 $NODE_MAJOR 不是工具链推荐版本；优先使用 DevEco/Command Line Tools 自带 Node" ;;
  esac
fi

if command -v java >/dev/null 2>&1; then
  JAVA_LINE="$(java -version 2>&1 | head -n 1)"
  say "  Java: $JAVA_LINE"
  case "$JAVA_LINE" in
    *'"17.'*|*'"21.'*) ok "JDK 17/21 符合 HarmonyOS 工具链要求" ;;
    *) warn "建议使用 JDK 17（6.0/6.1）或 JDK 21（26.0）；不要混用系统 JDK 25" ;;
  esac
fi

say ""
say "3) HarmonyOS 环境变量"
for v in COMMANDLINE_TOOL_DIR DEVECO_SDK_HOME OHOS_SDK_HOME JAVA_HOME; do
  if [ -n "${!v:-}" ]; then
    ok "$v=${!v}"
  else
    warn "$v 未设置"
  fi
done

if [ -n "${DEVECO_SDK_HOME:-}" ] && [ ! -d "$DEVECO_SDK_HOME" ]; then
  bad "DEVECO_SDK_HOME 指向的目录不存在: $DEVECO_SDK_HOME"
fi

say ""
say "4) 工程关键文件"
for f in \
  "$ROOT/build-profile.json5" \
  "$ROOT/hvigorfile.ts" \
  "$ROOT/oh-package.json5" \
  "$ROOT/hvigor/hvigor-config.json5" \
  "$ROOT/AppScope/app.json5" \
  "$ROOT/entry/src/main/module.json5" \
  "$ROOT/entry/src/main/ets/entryability/EntryAbility.ets" \
  "$ROOT/entry/src/main/ets/pages/Index.ets"; do
  if [ -f "$f" ]; then
    ok "${f#$ROOT/}"
  else
    bad "缺少 ${f#$ROOT/}"
  fi
done

say ""
if [ "$FAIL" -eq 0 ]; then
  say "结果: 环境看起来可用。下一步: cd \"$ROOT\" && ohpm install && hvigorw assembleHap"
  exit 0
else
  say "结果: 环境不完整。请参考 docs/ENVIRONMENT.md 安装 DevEco Studio 或 Command Line Tools。"
  exit 1
fi
