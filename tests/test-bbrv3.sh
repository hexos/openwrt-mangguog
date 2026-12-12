#!/usr/bin/env bash
# BBRv3 补丁集自检：7.4 补丁存在、内容正确、可被 stage 脚本自动选中。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

patch="$PROJECT_DIR/patches/kernel/bbrv3/kernel-7.4/bbr3/bbr3-7.4.patch"
[ -f "$patch" ] || { echo "缺少 7.4 BBRv3 补丁集"; exit 1; }

grep -q '^diff --git a/net/ipv4/tcp_bbr.c b/net/ipv4/tcp_bbr.c' "$patch" \
  || { echo "BBRv3 补丁缺少 tcp_bbr.c"; exit 1; }
grep -q '^+#define BBR_VERSION[[:space:]]*3' "$patch" \
  || { echo "BBRv3 补丁未声明 BBR_VERSION 3"; exit 1; }
grep -q '^+MODULE_VERSION(__stringify(BBR_VERSION));' "$patch" \
  || { echo "BBRv3 补丁缺少 MODULE_VERSION"; exit 1; }

# 模拟 OpenWrt 树，验证 stage 脚本按 KERNEL_PATCHVER 选中 7.4 补丁
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/target/linux/rockchip" "$tmp/target/linux/generic/backport-7.4"
printf 'KERNEL_PATCHVER:=7.4\n' > "$tmp/target/linux/rockchip/Makefile"

stage_script="$PROJECT_DIR/scripts/stage-bbrv3-patches.sh"
PROJECT_DIR="$PROJECT_DIR" bash "$stage_script" "$tmp" >/dev/null
[ -f "$tmp/target/linux/generic/backport-7.4/bbr3-7.4.patch" ] \
  || { echo "stage 脚本未把 7.4 补丁放入 backport-7.4"; exit 1; }
[ ! -f "$tmp/.bbrv3-skipped" ] || { echo "7.4 补丁存在但仍标记跳过"; exit 1; }

echo "OK: BBRv3 7.4 补丁集自检通过"
