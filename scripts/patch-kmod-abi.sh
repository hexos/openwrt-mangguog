#!/usr/bin/env bash
# 第三方 kmod 的 Linux ABI 兼容修补。
#
# 背景：Linux 6.15 删除了 net_device_ops.ndo_do_ioctl，等价物是签名相同的
# ndo_eth_ioctl。qmodem feed 里的 Fibocom/Quectel QMI 与 MHI 驱动仍在用旧成员，
# 在 6.18 上还能编，到 7.4 mainline 就编译失败：
#   error: 'const struct net_device_ops' has no member named 'ndo_do_ioctl'
# 本脚本在 feeds 安装之后、编译之前做幂等替换；找不到文件不算错误（feed 可能变化）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
if [ -z "$OPENWRT_DIR" ]; then
  die "用法: $0 <openwrt-dir>"
fi
need_dir "$OPENWRT_DIR"

kernel_series="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' \
    "$OPENWRT_DIR/target/linux/rockchip/Makefile"
)"
[ -n "$kernel_series" ] || die "无法读取 KERNEL_PATCHVER"

major="${kernel_series%%.*}"
rest="${kernel_series#*.}"
minor="${rest%%.*}"

if [ "$major" -lt 6 ] || { [ "$major" -eq 6 ] && [ "$minor" -lt 15 ]; }; then
  echo "==> 内核 ${kernel_series} 仍有 ndo_do_ioctl，跳过 kmod ABI 修补"
  exit 0
fi

patched=0
while IFS= read -r file; do
  [ -n "$file" ] || continue
  sed -i 's/^\([[:space:]]*\)\.ndo_do_ioctl\([[:space:]]*\)=/\1.ndo_eth_ioctl\2=/' "$file"
  echo "==> kmod ABI: ${file#"$OPENWRT_DIR"/}: ndo_do_ioctl -> ndo_eth_ioctl"
  patched=$((patched + 1))
done < <(grep -rl --include='*.c' -E '^[[:space:]]*\.ndo_do_ioctl[[:space:]]*=' \
           "$OPENWRT_DIR/feeds" 2>/dev/null || true)

echo "==> kmod ABI 兼容修补完成：${patched} 个文件（内核 ${kernel_series}）"
