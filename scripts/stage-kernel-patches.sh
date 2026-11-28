#!/usr/bin/env bash

# 放置两类“跟内核版本相关”的补丁：
#   1) patches/kernel/generic/  -> target/linux/generic/hack-<KERNEL_PATCHVER>/
#      （也支持 generic/hack/ 这种不分版本的上游布局）
#   2) patches/kernel/rockchip/ -> 直接 patch 到 OpenWrt 源码树（与内核版本无关，
#      当前为空目录，仅保留扩展点）
#
# 设计目标：跟随 openwrt main 的内核版本变化。当上游换了 KERNEL_PATCHVER、
# 老的 hack 目录不存在时，本脚本只告警并跳过，而不是让整次构建失败。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

PROJECT_DIR="${PROJECT_DIR:-$(project_dir)}"
kernel_patchver="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "$OPENWRT_DIR/target/linux/rockchip/Makefile"
)"
[ -n "$kernel_patchver" ] || die "无法检测 rockchip KERNEL_PATCHVER"

log "当前 rockchip KERNEL_PATCHVER=$kernel_patchver"

stage_patches() {
  local src="$1"
  local dst="$2"
  local fallback="${3:-}"

  [ -d "$src" ] || {
    log "没有本地补丁目录 ${src#"$PROJECT_DIR"/}，跳过"
    return 0
  }

  if [ ! -d "$dst" ]; then
    if [ -n "$fallback" ] && [ -d "$fallback" ]; then
      dst="$fallback"
    else
      warn "内核 $kernel_patchver 没有对应的补丁目录（${dst#"$OPENWRT_DIR"/}），跳过 ${src#"$PROJECT_DIR"/}"
      return 0
    fi
  fi

  log "正在把内核补丁放入 ${dst#"$OPENWRT_DIR"/}"
  rsync -a --include='*.patch' --exclude='*' "$src"/ "$dst"/
}

apply_openwrt_patches() {
  local src="$1"
  local patch_file
  local count=0

  [ -d "$src" ] || return 0

  while IFS= read -r -d '' patch_file; do
    log "正在应用 OpenWrt 源码树补丁: ${patch_file#"$PROJECT_DIR"/}"
    patch -d "$OPENWRT_DIR" -p1 --forward < "$patch_file"
    count=$((count + 1))
  done < <(find "$src" -name '*.patch' -type f -print0 | sort -z)

  if [ "$count" -eq 0 ]; then
    log "${src#"$PROJECT_DIR"/} 中没有补丁，跳过"
  fi
}

stage_patches \
  "$PROJECT_DIR/patches/kernel/generic" \
  "$OPENWRT_DIR/target/linux/generic/hack-$kernel_patchver" \
  "$OPENWRT_DIR/target/linux/generic/hack"

apply_openwrt_patches \
  "$PROJECT_DIR/patches/kernel/rockchip"
