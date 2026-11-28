#!/usr/bin/env bash
# 让 OpenWrt 的 DTB 编译参数适配新版 dtc。
#
# 内核捆绑的 dtc 自 Linux 6.18 起删除了 graph_child_address 检查项，而 OpenWrt 的
# include/image.mk 仍然把 -Wno-graph_child_address 传给 dtc，于是 DTB 直接失败：
#   FATAL ERROR: Unrecognized check name "graph_child_address"
# 丢弃该参数即可（老 dtc 最多对被影响的 DTS 报 warning），这也是上游 openwrt
# 对 u-boot 自己那份 Makefile.lib 采用的修法。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

IMAGE_MK="$OPENWRT_DIR/include/image.mk"
need_file "$IMAGE_MK"

STALE_CHECK="graph_child_address"

if ! grep -q -- "-Wno-${STALE_CHECK}" "$IMAGE_MK"; then
  log "include/image.mk 中已没有 -Wno-${STALE_CHECK}（无需修改）"
  exit 0
fi

# 只处理“单独占一行”的常见写法；若与其它参数同行则停下来，避免误删别的检查项。
if ! grep -E -- "-Wno-${STALE_CHECK}" "$IMAGE_MK" | grep -Eq "^[[:space:]]*-Wno-${STALE_CHECK}[[:space:]]*\\\\?$"; then
  die "include/image.mk 里的 -Wno-${STALE_CHECK} 与其它参数在同一行，需要手工处理"
fi

log "正在从 include/image.mk 移除已不存在的 dtc 检查项 -Wno-${STALE_CHECK}"
sed -i "/-Wno-${STALE_CHECK}/d" "$IMAGE_MK"

if grep -q -- "-Wno-${STALE_CHECK}" "$IMAGE_MK"; then
  die "移除 -Wno-${STALE_CHECK} 后仍然存在，请检查 $IMAGE_MK"
fi

for keep in -Wno-interrupt_provider -Wno-simple_bus_reg -Wno-unit_address_vs_reg; do
  grep -q -- "$keep" "$IMAGE_MK" || die "移除时误删了 ${keep}，请检查 $IMAGE_MK"
done

log "dtc 检查项兼容性已修正，剩余告警抑制参数："
grep -E -- '-Wno-[a-z_]+' "$IMAGE_MK" | sed 's/^[[:space:]]*/  /'
