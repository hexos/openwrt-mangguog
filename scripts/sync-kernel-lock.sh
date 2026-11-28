#!/usr/bin/env bash
# 兼容入口；把 kernel-mainline.json 锁写入 OpenWrt 内核树。
# 跨内核系列需要先安装该系列的 OpenWrt 移植集，否则本脚本会失败关闭。
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$script_dir/kernel-release.py" apply \
  "${1:?usage: sync-kernel-lock.sh <openwrt-dir>}" \
  --lock "${KERNEL_MAINLINE_LOCK_FILE:-$script_dir/../kernel-mainline.json}"
