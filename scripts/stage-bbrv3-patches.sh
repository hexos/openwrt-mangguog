#!/usr/bin/env bash

# 把本地 BBRv3 补丁集放进 target/linux/generic/backport-<KERNEL_PATCHVER>。
#
# 跟随 openwrt main：上游换内核后，本仓库可能还没有对应版本的 BBRv3 补丁集。
#   - 默认行为：告警 + 跳过 BBRv3（回退到内核自带 BBR v1），构建继续；
#     并写出 $OPENWRT_DIR/.bbrv3-skipped，供工作流判断“BBRv3 是否真的生效”。
#   - 严格模式：BBRV3_STRICT=1 时直接失败（想强制验证补丁是否可用时用）。
#
# 环境变量：
#   BBRV3_PATCH_ROOT    补丁根目录（默认 <repo>/patches/kernel/bbrv3）
#   BBRV3_PATCH_SUBDIR  子目录名（默认 bbr3）
#   BBRV3_STRICT        1 = 缺补丁集时失败

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

PROJECT_DIR="${PROJECT_DIR:-$(project_dir)}"
BBRV3_PATCH_ROOT="${BBRV3_PATCH_ROOT:-$PROJECT_DIR/patches/kernel/bbrv3}"
BBRV3_PATCH_SUBDIR="${BBRV3_PATCH_SUBDIR:-bbr3}"
skip_marker="$OPENWRT_DIR/.bbrv3-skipped"

kernel_patchver="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "$OPENWRT_DIR/target/linux/rockchip/Makefile"
)"
[ -n "$kernel_patchver" ] || die "无法检测 rockchip KERNEL_PATCHVER"

src="$BBRV3_PATCH_ROOT/kernel-$kernel_patchver/$BBRV3_PATCH_SUBDIR"

if [ ! -d "$src" ]; then
  available=""
  if [ -d "$BBRV3_PATCH_ROOT" ]; then
    for patch_dir in "$BBRV3_PATCH_ROOT"/kernel-*; do
      [ -d "$patch_dir" ] || continue
      version="${patch_dir##*/kernel-}"
      [ -n "$available" ] && available="$available, "
      available="$available$version"
    done
  fi
  [ -n "$available" ] || available="无"

  if [ "${BBRV3_STRICT:-0}" = "1" ]; then
    die "在 ${BBRV3_PATCH_ROOT#"$PROJECT_DIR"/} 下没有适用于内核 $kernel_patchver 的本地 BBRv3 补丁集（可用内核版本: $available），且 BBRV3_STRICT=1"
  fi

  warn "内核 $kernel_patchver 没有本地 BBRv3 补丁集（可用: $available），本次跳过 BBRv3，使用内核自带 BBR v1。"
  warn "要恢复 BBRv3：把对应内核版本的补丁放进 ${BBRV3_PATCH_ROOT#"$PROJECT_DIR"/}/kernel-$kernel_patchver/$BBRV3_PATCH_SUBDIR/。"
  : > "$skip_marker"
  exit 0
fi

dst="$OPENWRT_DIR/target/linux/generic/backport-$kernel_patchver"
if [ ! -d "$dst" ]; then
  if [ -d "$OPENWRT_DIR/target/linux/generic/backport" ]; then
    dst="$OPENWRT_DIR/target/linux/generic/backport"
  else
    die "内核 $kernel_patchver 没有 backport 目录（既无 backport-$kernel_patchver 也无 backport），无法放置 BBRv3 补丁"
  fi
fi

patch_count="$(find "$src" -maxdepth 1 -type f -name '*.patch' | wc -l | tr -d '[:space:]')"
if [ "$patch_count" -le 0 ]; then
  die "在 ${src#"$PROJECT_DIR"/} 中未找到 BBRv3 补丁"
fi

rm -f "$skip_marker"

log "正在把 $patch_count 个适用于内核 $kernel_patchver 的本地 BBRv3 补丁放入 ${dst#"$OPENWRT_DIR"/}"
while IFS= read -r -d '' patch_file; do
  cp "$patch_file" "$dst/"
done < <(find "$src" -maxdepth 1 -type f -name '*.patch' -print0 | sort -z)
