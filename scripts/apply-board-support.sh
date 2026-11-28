#!/usr/bin/env bash

# 把 Widora MangoPi M28C（RK3528）的板级支持注入 openwrt/openwrt 源码树。
#
# 设计目标：**跟随 openwrt main 的内核版本**，不把内核版本写死。
#
# 上游 openwrt/openwrt 只有 RK3528 SoC 模板与少数板子，没有 MangoPi M28C：
#   - 内核 DTS 缺失        -> 复制到 target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/
#   - 设备定义缺失         -> 追加到 target/linux/rockchip/image/armv8.mk
#   - U-Boot 变体与板级文件缺失 -> 插入 package/boot/uboot-rockchip/Makefile 并落地 board-support/
#
# DTS 选哪一份：
#   1) board/m28c/kernel/<KERNEL_PATCHVER>/dts/   —— 该内核版本的专用副本（存在时优先）
#   2) board/m28c/kernel/base/dts/                —— 通用基线（回退，覆盖所有未单独适配的版本）
#
# main 把内核从 6.18 挪到 6.19/7.0 后，脚本会自动改用新的 KERNEL_PATCHVER；
# 如果新内核的 DTS 标签发生变化，scripts/check-dts-labels.sh 会精确报出缺失项，
# 此时只需新增 board/m28c/kernel/<新版本>/dts/ 覆盖副本，无需改动 base。
#
# 全部操作都是“复制 + 追加/按锚点插入”，不修改已有行的内容；重复执行安全（幂等）。
#
# 用法: apply-board-support.sh <openwrt-dir>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

PROJECT_DIR="${PROJECT_DIR:-$(project_dir)}"
# BOARD_DIR 允许覆盖，便于回归测试指向临时目录
BOARD_DIR="${BOARD_DIR:-$PROJECT_DIR/board/m28c}"

need_dir "$BOARD_DIR"

ROCKCHIP_MK="$OPENWRT_DIR/target/linux/rockchip/Makefile"
ARMv8_MK="$OPENWRT_DIR/target/linux/rockchip/image/armv8.mk"
UBOOT_MK="$OPENWRT_DIR/package/boot/uboot-rockchip/Makefile"
KERNEL_DTS_DIR="$OPENWRT_DIR/target/linux/rockchip/files/arch/arm64/boot/dts/rockchip"
UBOOT_SUPPORT_DIR="$OPENWRT_DIR/package/boot/uboot-rockchip/board-support"

need_file "$ROCKCHIP_MK"
need_file "$ARMv8_MK"
need_file "$UBOOT_MK"

kernel_patchver="$(
  awk -F ':=' '/^KERNEL_PATCHVER:=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' "$ROCKCHIP_MK"
)"
[ -n "$kernel_patchver" ] || die "无法从 ${ROCKCHIP_MK#"$OPENWRT_DIR"/} 检测 KERNEL_PATCHVER"

# 内核完整版本号（例如 6.18.64），仅用于日志与摘要
kernel_version=""
kernel_details="$OPENWRT_DIR/target/linux/generic/kernel-$kernel_patchver"
if [ -f "$kernel_details" ]; then
  kernel_version="$(
    sed -n "s/^LINUX_VERSION-${kernel_patchver}[[:space:]]*=[[:space:]]*//p" "$kernel_details" | head -n 1
  )"
fi

log "检测到 rockchip KERNEL_PATCHVER=${kernel_patchver}${kernel_version:+（内核 ${kernel_patchver}${kernel_version}）}"

# ---------------------------------------------------------------
# 1. 选择并放置内核 DTS
# ---------------------------------------------------------------
if [ -d "$BOARD_DIR/kernel/$kernel_patchver/dts" ]; then
  dts_src="$BOARD_DIR/kernel/$kernel_patchver/dts"
  dts_kind="专用（kernel/$kernel_patchver）"
else
  dts_src="$BOARD_DIR/kernel/base/dts"
  dts_kind="通用基线（kernel/base）"
  warn "内核 $kernel_patchver 没有专用 DTS 集，回退到 kernel/base。"
  warn "如果 check-dts-labels.sh 报告标签缺失，请在 board/m28c/kernel/$kernel_patchver/dts 放一份修正后的 DTS 副本。"
fi

need_dir "$dts_src"
need_file "$dts_src/rk3528-mangopi-m28c.dts"
need_file "$dts_src/rk3528-mangopi-m28.dtsi"

mkdir -p "$KERNEL_DTS_DIR"
for dts in "$dts_src"/*.dts "$dts_src"/*.dtsi; do
  [ -f "$dts" ] || continue
  cp -f "$dts" "$KERNEL_DTS_DIR/"
  log "已放置内核 DTS: arch/arm64/boot/dts/rockchip/$(basename "$dts")"
done

need_file "$KERNEL_DTS_DIR/rk3528-mangopi-m28c.dts"
need_file "$KERNEL_DTS_DIR/rk3528-mangopi-m28.dtsi"

# ---------------------------------------------------------------
# 2. 设备定义（target/linux/rockchip/image/armv8.mk）
# ---------------------------------------------------------------
if grep -q '^define Device/widora_mangopi-m28c$' "$ARMv8_MK"; then
  log "设备定义 widora_mangopi-m28c 已存在，跳过"
else
  need_file "$BOARD_DIR/rockchip-armv8-device.mk"
  {
    printf '\n'
    cat "$BOARD_DIR/rockchip-armv8-device.mk"
  } >> "$ARMv8_MK"
  log "已追加设备定义 widora_mangopi-m28c 到 ${ARMv8_MK#"$OPENWRT_DIR"/}"
fi

grep -q '^define Device/widora_mangopi-m28c$' "$ARMv8_MK" \
  || die "设备定义追加失败：$ARMv8_MK 中找不到 define Device/widora_mangopi-m28c"
grep -q '^TARGET_DEVICES += widora_mangopi-m28c$' "$ARMv8_MK" \
  || die "设备注册失败：$ARMv8_MK 中找不到 TARGET_DEVICES += widora_mangopi-m28c"

# ---------------------------------------------------------------
# 3. U-Boot 板级支持
# ---------------------------------------------------------------
need_dir "$BOARD_DIR/uboot"

mkdir -p "$UBOOT_SUPPORT_DIR/arch/arm/dts" "$UBOOT_SUPPORT_DIR/configs"
rsync -a --delete --exclude='README.md' "$BOARD_DIR/uboot/" "$UBOOT_SUPPORT_DIR/"
log "已放置 U-Boot 板级文件: package/boot/uboot-rockchip/board-support/"

need_file "$UBOOT_SUPPORT_DIR/configs/mangopi-m28c-rk3528_defconfig"

if grep -q '^define U-Boot/mangopi-m28c-rk3528$' "$UBOOT_MK"; then
  log "U-Boot 变体 mangopi-m28c-rk3528 已存在，跳过"
else
  need_file "$BOARD_DIR/uboot-rockchip-device.mk"

  anchor='$(eval $(call BuildPackage/U-Boot))'
  grep -qF "$anchor" "$UBOOT_MK" \
    || die "在 ${UBOOT_MK#"$OPENWRT_DIR"/} 中找不到插入锚点: $anchor"

  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"' EXIT

  awk -v marker="$anchor" -v snippet="$BOARD_DIR/uboot-rockchip-device.mk" '
    !done && index($0, marker) == 1 {
      print ""
      while ((getline line < snippet) > 0) print line
      close(snippet)
      done = 1
    }
    { print }
  ' "$UBOOT_MK" > "$tmp_file"

  grep -q '^define U-Boot/mangopi-m28c-rk3528$' "$tmp_file" \
    || die "U-Boot 变体插入失败，请检查插入锚点是否被上游改动"

  # 位置校验：变体必须插在 BuildPackage 求值语句之前，且锚点只能出现一次。
  anchor_count="$(grep -cF -- "$anchor" "$tmp_file" || echo 0)"
  [ "$anchor_count" -eq 1 ] \
    || die "插入后 BuildPackage 求值语句出现 $anchor_count 次，锚点可能已被上游改动"

  variant_line="$(grep -n '^define U-Boot/mangopi-m28c-rk3528$' "$tmp_file" | head -n 1 | cut -d: -f1 || true)"
  anchor_line="$(grep -nF -- "$anchor" "$tmp_file" | tail -n 1 | cut -d: -f1 || true)"
  [ -n "$variant_line" ] && [ -n "$anchor_line" ] || die "无法确定 U-Boot 变体与锚点的行号"
  [ "$variant_line" -lt "$anchor_line" ] \
    || die "U-Boot 变体被插入到 BuildPackage 之后（$variant_line >= $anchor_line），不会生效"

  cat "$tmp_file" > "$UBOOT_MK"
  log "已插入 U-Boot 变体 mangopi-m28c-rk3528 到 ${UBOOT_MK#"$OPENWRT_DIR"/}"
fi

grep -q '^UBOOT_TARGETS += mangopi-m28c-rk3528$' "$UBOOT_MK" \
  || die "UBOOT_TARGETS 中缺少 mangopi-m28c-rk3528"
grep -q '^define U-Boot/mangopi-m28c-rk3528$' "$UBOOT_MK" \
  || die "U-Boot 变体 mangopi-m28c-rk3528 未注册成功"

# ---------------------------------------------------------------
# 4. 自检与摘要
# ---------------------------------------------------------------
need_file "$KERNEL_DTS_DIR/rk3528-mangopi-m28c.dts"
need_file "$UBOOT_SUPPORT_DIR/arch/arm/dts/rk3528-mangopi-m28c.dts"
need_file "$UBOOT_SUPPORT_DIR/arch/arm/dts/rk3528-mangopi-m28c-u-boot.dtsi"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    printf '## M28C 板级支持\n\n'
    printf '| 项目 | 值 |\n'
    printf '| --- | --- |\n'
    printf '| 设备 | `widora_mangopi-m28c` |\n'
    printf '| 内核补丁版本 | `%s` |\n' "$kernel_patchver"
    printf '| 内核版本 | `%s` |\n' "${kernel_patchver}${kernel_version:-（未知）}"
    printf '| 设备 DTS 来源 | %s |\n' "$dts_kind"
    printf '| U-Boot 变体 | `mangopi-m28c-rk3528` |\n'
    printf '| U-Boot defconfig | `mangopi-m28c-rk3528_defconfig` |\n'
  } >> "$GITHUB_STEP_SUMMARY"
fi

log "M28C 板级支持注入完成（DTS 来源：$dts_kind；内核：$kernel_patchver${kernel_version:+${kernel_version}}）"
