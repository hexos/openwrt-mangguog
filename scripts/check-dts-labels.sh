#!/usr/bin/env bash

# DTS 标签预检：确认 M28C 板级 DTS 引用的每个 `&label` 在**当前内核源码树**里都存在。
#
# 为什么需要它：
#   M28C 的 DTS 引用了 RK3528 SoC 的节点（USB / thermal / PWM / pinctrl 等），
#   这些节点来自内核源码 + openwrt 的 rockchip 回移补丁。openwrt main 换成新内核后，
#   节点可能被改名、合并或移除，dtc 才会在编译阶段报错。
#   提前在 `make target/linux/prepare` 之后做这项检查，可以把“3 小时后失败”
#   变成“30 秒内失败 + 精确缺失清单”。
#
# 依赖：先执行 `make target/linux/prepare`（或 --dry 用已有 build_dir）。
#
# 用法: check-dts-labels.sh <openwrt-dir>
# 环境变量：
#   KERNEL_DIR  直接指定内核源码树（默认自动在 build_dir 里找），便于测试

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

PROJECT_DIR="${PROJECT_DIR:-$(project_dir)}"

ROCKCHIP_MK="$OPENWRT_DIR/target/linux/rockchip/Makefile"
need_file "$ROCKCHIP_MK"

kernel_patchver="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "$ROCKCHIP_MK"
)"
[ -n "$kernel_patchver" ] || die "无法检测 rockchip KERNEL_PATCHVER"

# ---------------------------------------------------------------
# 定位已准备的内核源码树
# ---------------------------------------------------------------
kernel_dir="${KERNEL_DIR:-}"
if [ -z "$kernel_dir" ]; then
  shopt -s nullglob
  # 现代 OpenWrt 把内核解到两级目录：
  #   build_dir/target-<arch>_<libc>/linux-<board>_<subtarget>/linux-<version>/
  # 老版本是单级：build_dir/target-*/linux-<board>_<subtarget>/。
  # 两种都要试，否则会误报“没有准备好的内核树”。
  for candidate in \
    "$OPENWRT_DIR"/build_dir/target-*/linux-*/linux-*/ \
    "$OPENWRT_DIR"/build_dir/target-*/linux-*/; do
    [ -d "$candidate/arch/arm64/boot/dts/rockchip" ] || continue
    kernel_dir="$candidate"
    break
  done
  shopt -u nullglob
fi

if [ -z "$kernel_dir" ]; then
  die "没有找到已准备的内核源码树，已查找：
  build_dir/target-*/linux-*/linux-*/arch/arm64/boot/dts/rockchip（现代布局）
  build_dir/target-*/linux-*/arch/arm64/boot/dts/rockchip（旧布局）
在 ${OPENWRT_DIR} 下。
请先运行：cd ${OPENWRT_DIR} && make target/linux/prepare"
fi
need_dir "$kernel_dir"

kern_dts_dir="$kernel_dir/arch/arm64/boot/dts/rockchip"
need_dir "$kern_dts_dir"

if [ ! -f "$kern_dts_dir/rk3528.dtsi" ]; then
  die "内核树里没有 rk3528.dtsi：上游可能移除了 RK3528 支持，或内核 DTS 布局发生变化。
内核树：$kernel_dir"
fi

# ---------------------------------------------------------------
# 我们注入的 DTS（以 OpenWrt 源码树里的副本为准）
# ---------------------------------------------------------------
our_dts_dir="$OPENWRT_DIR/target/linux/rockchip/files/arch/arm64/boot/dts/rockchip"
need_dir "$our_dts_dir"
need_file "$our_dts_dir/rk3528-mangopi-m28c.dts"
need_file "$our_dts_dir/rk3528-mangopi-m28.dtsi"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

provided="$tmp_dir/provided"
refs="$tmp_dir/refs"

collect_labels() {
  # 只取行首的 `label:` 形式（节点标签）。
  # 用 awk 而不是 grep -o | sed | tr 管道：后者在某些 shell/grep 组合下会因为
  # 空匹配/退出码把整段输出吞掉（实测 CI 里连板级 DTS 的标签都取不到）。
  awk '
    /^[ \t]*[A-Za-z0-9_]+[ \t]*:/ {
      line = $0
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]*:.*/, "", line)
      print line
    }
  ' "$@" 2>/dev/null || true
}

# 只统计 RK3528 及其 #include 闭包 + 我们自己的 DTS。
# 不统计整个 rockchip 目录：别的 SoC 可能恰好有同名标签（例如 rk3568 的 pwm3），
# 那样会掩盖 RK3528 侧真实发生的重命名/删除。
shopt -s nullglob
# 用 .dtsi（SoC 级与共用 dtsi）作为种子；不含各板子的 .dts，避免别的板子定义的标签掩盖问题
rk_dts_files=("$kern_dts_dir"/rk3528*.dtsi)
our_dts_files=("$our_dts_dir"/*.dts "$our_dts_dir"/*.dtsi)
shopt -u nullglob

[ "${#rk_dts_files[@]}" -gt 0 ] || die "内核树里没有任何 rk3528*.dtsi 文件：$kern_dts_dir"
[ "${#our_dts_files[@]}" -gt 0 ] || die "板级 DTS 目录为空：$our_dts_dir"

# 解析 #include "..." 的传递闭包（例如 rk3528-pinctrl.dtsi -> rockchip-pinconf.dtsi），
# 否则 pcfg_pull_up 这类共享标签会被误判为缺失。
declare -A seen=()
queue=()
for f in "${rk_dts_files[@]}"; do queue+=("$(basename "$f")"); done
for f in "${our_dts_files[@]}"; do
  while IFS= read -r inc; do
    [ -n "$inc" ] || continue
    [ -f "$kern_dts_dir/$inc" ] && queue+=("$inc")
  done < <(sed -n 's/^[[:space:]]*#include[[:space:]]*"\([^"]*\)".*/\1/p' "$f")
done

reachable=()
while [ "${#queue[@]}" -gt 0 ]; do
  current="${queue[0]}"
  queue=("${queue[@]:1}")
  [ -n "$current" ] || continue
  [ -n "${seen[$current]:-}" ] && continue
  seen[$current]=1
  [ -f "$kern_dts_dir/$current" ] || continue
  reachable+=("$kern_dts_dir/$current")
  while IFS= read -r inc; do
    [ -n "$inc" ] || continue
    [ -f "$kern_dts_dir/$inc" ] || continue
    [ -n "${seen[$inc]:-}" ] || queue+=("$inc")
  done < <(sed -n 's/^[[:space:]]*#include[[:space:]]*"\([^"]*\)".*/\1/p' "$kern_dts_dir/$current")
done

[ "${#reachable[@]}" -gt 0 ] || die "没有从 RK3528 DTS 解析出任何内核 dtsi 文件"

# 内核树里 RK3528 DTS 闭包（含 pinctrl、pinconf、openwrt 回移补丁）定义的标签
collect_labels "${reachable[@]}" >> "$provided"
kern_label_count="$(wc -l < "$provided" | tr -d '[:space:]')"
# 我们自己的 DTS 里定义的标签（fan、cpu_fan_* 等）
collect_labels "${our_dts_files[@]}" >> "$provided"
our_label_count="$(( $(wc -l < "$provided" | tr -d '[:space:]') - kern_label_count ))"

grep -hoE '&[A-Za-z0-9_]+' "${our_dts_files[@]}" 2>/dev/null \
  | sed 's/^&//' >> "$refs" || true

sort -u -o "$provided" "$provided"
sort -u -o "$refs" "$refs"

ref_count="$(wc -l < "$refs" | tr -d '[:space:]')"
if [ "$ref_count" -eq 0 ]; then
  die "没有从 $our_dts_dir 提取到任何 &label 引用，检查脚本或 DTS 是否被破坏"
fi

missing="$tmp_dir/missing"
comm -23 "$refs" "$provided" > "$missing" || true
missing_count="$(wc -l < "$missing" | tr -d '[:space:]')"

log "内核 DTS 树: ${kernel_dir#"$OPENWRT_DIR"/}"
log "KERNEL_PATCHVER=$kernel_patchver，DTS 引用标签 $ref_count 个"
log "内核闭包文件 ${#reachable[@]} 个，定义标签 $kern_label_count 个；板级 DTS 定义标签 $our_label_count 个"
log "板级 DTS 标签样本: $(grep -m1 -E '^[[:space:]]*[A-Za-z0-9_]+[[:space:]]*:' "${our_dts_files[0]}" 2>/dev/null | sed 's/^[[:space:]]*//' || echo '(无)')"

if [ "$missing_count" -gt 0 ]; then
  echo ""
  echo "以下 &label 在当前内核树中找不到定义："
  sed 's/^/  - /' "$missing"
  echo ""
  echo "处理方式（任选其一）："
  echo "  1) 如果只是标签改名，在 board/m28c/kernel/$kernel_patchver/dts/ 放一份修正后的 DTS 副本"
  echo "     （脚本会优先使用该版本专用副本，无需改动 kernel/base）。"
  echo "  2) 如果节点来自 openwrt 回移补丁且补丁被合并/删除，优先改用新内核里的正式节点名。"
  echo "  3) 确认是上游临时回归时，可先用 OPENWRT_SKIP_DTS_CHECK=1 跳过预检并观察编译结果。"
  if [ "${OPENWRT_SKIP_DTS_CHECK:-0}" = "1" ]; then
    warn "OPENWRT_SKIP_DTS_CHECK=1，按用户要求忽略上述缺失"
    exit 0
  fi
  exit 1
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    printf '## DTS 标签预检\n\n'
    printf '| 项目 | 值 |\n'
    printf '| --- | --- |\n'
    printf '| KERNEL_PATCHVER | `%s` |\n' "$kernel_patchver"
    printf '| 引用标签 | `%s` |\n' "$ref_count"
    printf '| 缺失标签 | `0` |\n'
  } >> "$GITHUB_STEP_SUMMARY"
fi

log "DTS 标签预检通过：$ref_count 个引用全部在内核树中有定义"
