#!/usr/bin/env bash
# 让 OpenWrt 的 mac80211（backports）能在 mainline 7.x 上编译。
#
# Linux 7.x 把 wireless_nlevent_flush() 改成带 netns 参数：
#   void wireless_nlevent_flush(struct net *net);
# backports-7.2 仍按无参调用，编译直接失败：
#   net/wireless/core.c:1852: error: too few arguments to function
#   'wireless_nlevent_flush'; expected 1, have 0
# mainline 自己的调用点是 wireless_nlevent_flush(dev_net(dev))，这里补同一个补丁。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
if [ -z "$OPENWRT_DIR" ]; then
  die "用法: $0 <openwrt-dir>"
fi
need_dir "$OPENWRT_DIR"

PROJECT_DIR="${PROJECT_DIR:-$(project_dir)}"
PATCH_SRC="$PROJECT_DIR/patches/mac80211/999-wireless-nlevent-flush-netns.patch"
need_file "$PATCH_SRC"

kernel_series="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' \
    "$OPENWRT_DIR/target/linux/rockchip/Makefile"
)"
[ -n "$kernel_series" ] || die "无法读取 KERNEL_PATCHVER"
major="${kernel_series%%.*}"

if [ "$major" -lt 7 ]; then
  echo "==> 内核 ${kernel_series} 的 wireless_nlevent_flush 仍无参数，跳过 mac80211 兼容补丁"
  exit 0
fi

pkg_dir="$OPENWRT_DIR/package/kernel/mac80211"
if [ ! -d "$pkg_dir" ]; then
  echo "==> 当前 profile 不含 mac80211 包，跳过"
  exit 0
fi

dest_dir="$pkg_dir/patches/subsys"
mkdir -p "$dest_dir"
dest="$dest_dir/$(basename "$PATCH_SRC")"
if cmp -s "$PATCH_SRC" "$dest"; then
  echo "==> mac80211 兼容补丁已存在：${dest#"$OPENWRT_DIR"/}"
else
  cp "$PATCH_SRC" "$dest"
  echo "==> 已安装 mac80211 兼容补丁：${dest#"$OPENWRT_DIR"/}"
fi
