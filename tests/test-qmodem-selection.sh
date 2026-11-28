#!/usr/bin/env bash

# 校验“用 QModem 取代 mt5700m”的选型结果：
#   1. profiles/m28c/packages.txt 选的是 qmodem / qmodem-smsd / luci-app-qmodem-next
#   2. 不再包含 mt5700m 相关包
#   3. 旧版 luci-app-qmodem 被显式禁用（与 next 互斥）
#   4. QModem 以 feed 形式接入（src-git），package-sources.conf 里不再有 mt5700m
#   5. 工作流的必需/禁用清单与选型一致（不能把 qmodem 的硬依赖列为禁用）

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROFILE="$PROJECT_DIR/profiles/m28c/packages.txt"
FEEDS="$PROJECT_DIR/feeds/third-party.feeds"
SOURCES="$PROJECT_DIR/feeds/package-sources.conf"
WORKFLOW="$PROJECT_DIR/.github/workflows/build-openwrt.yml"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'ok: %s\n' "$*"
}

# --- 1. profile 选型 ---
for pkg in qmodem qmodem-smsd luci-app-qmodem-next; do
  grep -Fqx -- "$pkg" "$PROFILE" || fail "packages.txt 缺少: $pkg"
done
pass "packages.txt 选中 qmodem 三件套"

for pkg in luci-app-mt5700m luci-i18n-mt5700m-zh-cn mt5700m-transport; do
  if grep -Fqx -- "$pkg" "$PROFILE"; then
    fail "packages.txt 仍包含 mt5700m 包: $pkg"
  fi
done
pass "mt5700m 相关包已全部移除"

for pkg in luci-app-qmodem qmodem_monitor; do
  grep -Fqx -- "-$pkg" "$PROFILE" || fail "packages.txt 缺少禁用项: -$pkg"
done
pass "旧版 luci-app-qmodem 与独立监控前端已禁用"

# 与 QModem 冲突/重复的组件必须禁用，且不能连坐禁用 sms-forwarder-next
for pkg in sms-forwarder sms-tool modemmanager luci-proto-modemmanager; do
  grep -Fqx -- "-$pkg" "$PROFILE" || fail "packages.txt 缺少禁用项: -$pkg"
done
if grep -Fqx -- "-sms-forwarder-next" "$PROFILE"; then
  fail "packages.txt 错误地禁用了 sms-forwarder-next（luci-app-qmodem-next 依赖它）"
fi
pass "sms-forwarder(旧)/sms-tool/ModemManager 已禁用，sms-forwarder-next 保留"

# --- 2. QModem 以 feed 接入 ---
grep -Eq '^src-git[[:space:]]+qmodem[[:space:]]+https://github\.com/FUjr/QModem\.git;' "$FEEDS" \
  || fail "third-party.feeds 没有 QModem feed"
grep -Eq 'FUjr/QModem\.git;main$' "$FEEDS" || fail "QModem feed 分支不是 main"
pass "third-party.feeds 已接入 FUjr/QModem (main)"

if grep -Eq '^mt5700m[[:space:]]' "$SOURCES"; then
  fail "package-sources.conf 仍在克隆 mt5700m"
fi
pass "package-sources.conf 已无 mt5700m"

# --- 3. 工作流清单一致性 ---
for pkg in qmodem qmodem-smsd luci-app-qmodem-next; do
  awk '/^          required_packages="$/,/^          "$/' "$WORKFLOW" | grep -Fq -- "$pkg" \
    || fail "工作流必需包清单缺少: $pkg"
done
pass "工作流必需包清单包含 qmodem 三件套"

# 这些是 qmodem / luci-app-qmodem-next 的硬依赖，被列入禁用会导致构建必然失败
for pkg in ubus-at-daemon tom_modem sms-tool_q modem_scan sms-forwarder-next qmodem qmodem-smsd luci-app-qmodem-next; do
  if awk '/disabled_packages="$/,/^          "$/' "$WORKFLOW" | grep -Fqx -- "$pkg"; then
    fail "工作流禁用清单错误地包含依赖包: $pkg"
  fi
done
pass "工作流禁用清单没有误伤 qmodem 依赖"

grep -Fq -- "luci-app-qmodem" "$WORKFLOW" || fail "工作流没有校验旧版 luci-app-qmodem 被禁用"
pass "工作流仍校验旧版 luci-app-qmodem"

# --- 4. 回归：mt5700m 测试脚本应已替换 ---
[ ! -f "$PROJECT_DIR/tests/test-mt5700m-selection.sh" ] \
  || fail "旧的 test-mt5700m-selection.sh 仍然存在"

printf '\nQModem 选型校验通过\n'
