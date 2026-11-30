#!/usr/bin/env bash

# 校验“跟随 openwrt main 内核版本”的板级支持逻辑：
#   1. 在精简的“假 OpenWrt 源码树”上注入 M28C 板级支持（含任意内核版本）
#   2. 内核 DTS 的版本选择：专用副本优先，否则回退 kernel/base（且不再因版本失败）
#   3. 设备定义 / U-Boot 变体插入位置正确、可重复执行
#   4. check-dts-labels.sh：能发现缺失标签，标签齐全时通过

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${PROJECT_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}"
export PROJECT_DIR

APPLY_SCRIPT="$PROJECT_DIR/scripts/apply-board-support.sh"
CHECK_SCRIPT="$PROJECT_DIR/scripts/check-dts-labels.sh"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'ok: %s\n' "$*"
}

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

# 构造最小可用的 OpenWrt 源码树骨架
make_fake_tree() {
  local root="$1"
  local patchver="$2"

  mkdir -p "$root/target/linux/rockchip/image"
  mkdir -p "$root/target/linux/rockchip/armv8"
  mkdir -p "$root/target/linux/generic"
  mkdir -p "$root/package/boot/uboot-rockchip"

  cat > "$root/target/linux/rockchip/Makefile" <<EOF
BOARD:=rockchip
KERNEL_PATCHVER:=$patchver
EOF

  printf 'LINUX_VERSION-%s = .64\n' "$patchver" > "$root/target/linux/generic/kernel-$patchver"

  cat > "$root/target/linux/rockchip/image/armv8.mk" <<'EOF'
# SPDX-License-Identifier: GPL-2.0-only

define Device/rk3528
  SOC := rk3528
  KERNEL_LOADADDR := 0x03000000
endef

define Device/hinlink_h28k
  $(Device/rk3528)
  DEVICE_VENDOR := HINLINK
  DEVICE_MODEL := H28K
endef
TARGET_DEVICES += hinlink_h28k
EOF

  cat > "$root/package/boot/uboot-rockchip/Makefile" <<'EOF'
# SPDX-License-Identifier: GPL-2.0-only

define U-Boot/rk3528/Default
  BUILD_SUBTARGET:=armv8
  DEPENDS:=+PACKAGE_u-boot-$(1):trusted-firmware-a-rk3528
  ATF:=rk3528_bl31_v1.20.elf
  TPL:=rk3528_ddr_1056MHz_v1.11.bin
endef

define U-Boot/hinlink-h28k-rk3528
  $(U-Boot/rk3528/Default)
  NAME:=HINLINK H28K
  BUILD_DEVICES:= \
    hinlink_h28k
endef

UBOOT_TARGETS := \
  hinlink-h28k-rk3528

UBOOT_CONFIGURE_VARS += USE_PRIVATE_LIBGCC=yes

define Build/InstallDev
	$(INSTALL_DIR) $(STAGING_DIR_IMAGE)
endef

$(eval $(call BuildPackage/U-Boot))
EOF
}

assert_common_injection() {
  local tree="$1"
  local dts_dir="$tree/target/linux/rockchip/files/arch/arm64/boot/dts/rockchip"
  local armv8_mk="$tree/target/linux/rockchip/image/armv8.mk"
  local uboot_mk="$tree/package/boot/uboot-rockchip/Makefile"

  [ -f "$dts_dir/rk3528-mangopi-m28c.dts" ] || fail "缺少内核 DTS"
  [ -f "$dts_dir/rk3528-mangopi-m28.dtsi" ] || fail "缺少内核 DTS 头"

  grep -qx 'define Device/widora_mangopi-m28c' "$armv8_mk" || fail "armv8.mk 未追加设备定义"
  grep -qx 'TARGET_DEVICES += widora_mangopi-m28c' "$armv8_mk" || fail "armv8.mk 未注册设备"
  grep -qx 'define Device/hinlink_h28k' "$armv8_mk" || fail "注入破坏了原有设备定义"

  grep -qx 'define U-Boot/mangopi-m28c-rk3528' "$uboot_mk" || fail "uboot 未注册变体"
  grep -qx 'UBOOT_TARGETS += mangopi-m28c-rk3528' "$uboot_mk" || fail "UBOOT_TARGETS 未追加"
  grep -qx 'define Build/Prepare' "$uboot_mk" || fail "缺少 Build/Prepare 钩子"

  local anchor_line variant_line
  anchor_line="$(grep -nF '$(eval $(call BuildPackage/U-Boot))' "$uboot_mk" | tail -n 1 | cut -d: -f1)"
  variant_line="$(grep -nF 'define U-Boot/mangopi-m28c-rk3528' "$uboot_mk" | head -n 1 | cut -d: -f1)"
  [ "$variant_line" -lt "$anchor_line" ] || fail "U-Boot 变体插在 BuildPackage 之后"

  [ -f "$tree/package/boot/uboot-rockchip/board-support/configs/mangopi-m28c-rk3528_defconfig" ] \
    || fail "缺少 U-Boot defconfig"
}

# ---------------------------------------------------------------
# 1. 当前内核版本（6.18）注入
# ---------------------------------------------------------------
tree="$workdir/openwrt-618"
make_fake_tree "$tree" "6.18"

bash "$APPLY_SCRIPT" "$tree" > "$workdir/apply-618.log" 2>&1 \
  || { cat "$workdir/apply-618.log"; fail "apply-board-support.sh 在 6.18 树上失败"; }
assert_common_injection "$tree"
pass "6.18 树注入成功（DTS 回退 kernel/base）"

# ---------------------------------------------------------------
# 2. 内核版本变化（7.0）不再被拒绝，自动回退 base
# ---------------------------------------------------------------
tree_new="$workdir/openwrt-70"
make_fake_tree "$tree_new" "7.0"

bash "$APPLY_SCRIPT" "$tree_new" > "$workdir/apply-70.log" 2>&1 \
  || { cat "$workdir/apply-70.log"; fail "apply-board-support.sh 在 7.0 树上失败（不应再拒绝新内核）"; }
assert_common_injection "$tree_new"
grep -q '回退到 kernel/base' "$workdir/apply-70.log" \
  || { cat "$workdir/apply-70.log"; fail "7.0 回退时没有给出告警"; }
pass "7.0 树注入成功，并提示回退到 kernel/base"

# 6.12 也应可用（不再有版本闸门）
tree_612="$workdir/openwrt-612"
make_fake_tree "$tree_612" "6.12"
bash "$APPLY_SCRIPT" "$tree_612" > "$workdir/apply-612.log" 2>&1 \
  || { cat "$workdir/apply-612.log"; fail "6.12 树被拒绝，版本闸门没有去掉"; }
pass "6.12 树不再被拒绝"

# ---------------------------------------------------------------
# 3. 版本专用 DTS 覆盖优先于 base
# ---------------------------------------------------------------
board_copy="$workdir/board-override"
cp -a "$PROJECT_DIR/board/m28c" "$board_copy"
mkdir -p "$board_copy/kernel/7.0/dts"
cp "$board_copy/kernel/base/dts/rk3528-mangopi-m28.dtsi" "$board_copy/kernel/7.0/dts/"
{
  printf '// OVERRIDE-MARKER-7.0\n'
  cat "$board_copy/kernel/base/dts/rk3528-mangopi-m28c.dts"
} > "$board_copy/kernel/7.0/dts/rk3528-mangopi-m28c.dts"

tree_ovr="$workdir/openwrt-ovr"
make_fake_tree "$tree_ovr" "7.0"
BOARD_DIR="$board_copy" bash "$APPLY_SCRIPT" "$tree_ovr" > "$workdir/apply-ovr.log" 2>&1 \
  || { cat "$workdir/apply-ovr.log"; fail "使用版本专用 DTS 覆盖时注入失败"; }

grep -q 'OVERRIDE-MARKER-7.0' \
  "$tree_ovr/target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/rk3528-mangopi-m28c.dts" \
  || fail "版本专用 DTS 没有覆盖 base"
grep -q 'kernel/7.0' "$workdir/apply-ovr.log" || fail "日志没有标明使用了 7.0 专用 DTS"
pass "kernel/7.0/dts 覆盖优先级正确"

# ---------------------------------------------------------------
# 4. 幂等
# ---------------------------------------------------------------
bash "$APPLY_SCRIPT" "$tree" > "$workdir/apply-618-2.log" 2>&1 \
  || { cat "$workdir/apply-618-2.log"; fail "第二次执行失败"; }

[ "$(grep -c '^define Device/widora_mangopi-m28c$' "$tree/target/linux/rockchip/image/armv8.mk")" -eq 1 ] \
  || fail "设备定义被重复追加"
[ "$(grep -c '^define U-Boot/mangopi-m28c-rk3528$' "$tree/package/boot/uboot-rockchip/Makefile")" -eq 1 ] \
  || fail "U-Boot 变体被重复插入"
[ "$(grep -c '^define Build/Prepare$' "$tree/package/boot/uboot-rockchip/Makefile")" -eq 1 ] \
  || fail "Build/Prepare 被重复插入"
pass "重复执行具备幂等性"

# ---------------------------------------------------------------
# 5. check-dts-labels.sh：缺失 -> 失败；齐全 -> 通过
# ---------------------------------------------------------------
our_dts="$tree/target/linux/rockchip/files/arch/arm64/boot/dts/rockchip"
kernel_dir="$tree/build_dir/target-aarch64_generic/linux-6.18.64"
kern_dts="$kernel_dir/arch/arm64/boot/dts/rockchip"
mkdir -p "$kern_dts"

# 5a. 只提供极少的标签，应当报缺失
cat > "$kern_dts/rk3528.dtsi" <<'EOF'
/ {
	soc: soc {
		uart0: serial@ff9f0000 {
			status = "disabled";
		};
	};
};
EOF

if KERNEL_DIR="$kernel_dir" bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-bad.log" 2>&1; then
  fail "标签缺失时 check-dts-labels.sh 本应失败"
fi
grep -q '找不到定义' "$workdir/dts-bad.log" \
  || { cat "$workdir/dts-bad.log"; fail "标签缺失时没有给出缺失清单"; }
grep -q 'usb_host0_xhci\|combphy\|soc_thermal' "$workdir/dts-bad.log" \
  || { cat "$workdir/dts-bad.log"; fail "缺失清单里没有出现关键标签"; }
pass "check-dts-labels.sh 能发现缺失标签"

# 5b. 把 DTS 引用的所有标签都定义出来，应当通过
refs="$(grep -hoE '&[A-Za-z0-9_]+' "$our_dts"/*.dts "$our_dts"/*.dtsi | sed 's/^&//' | sort -u)"
[ -n "$refs" ] || fail "没能从板级 DTS 提取到标签引用"

{
  echo "/ {"
  echo "	soc: soc {"
  for label in $refs; do
    printf '\t\t%s: node-%s {\n\t\t\tstatus = "okay";\n\t\t};\n' "$label" "$label"
  done
  echo "	};"
  echo "};"
} > "$kern_dts/rk3528.dtsi"

generated_lines="$(wc -l < "$kern_dts/rk3528.dtsi" | tr -d '[:space:]')"
generated_labels="$(grep -cE '^[[:space:]]*[A-Za-z0-9_]+[[:space:]]*:' "$kern_dts/rk3528.dtsi" || true)"
[ "$generated_labels" -gt 60 ] \
  || fail "测试构造的内核 dtsi 标签数异常（lines=$generated_lines labels=$generated_labels refs=$(printf '%s\n' "$refs" | wc -l)）"

KERNEL_DIR="$kernel_dir" bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-ok.log" 2>&1 \
  || { cat "$workdir/dts-ok.log"; fail "标签齐全时 check-dts-labels.sh 仍然失败"; }
pass "check-dts-labels.sh 在标签齐全时通过"

# 5c. 内核树缺失 rk3528.dtsi 时应给出明确错误
rm -f "$kern_dts/rk3528.dtsi"
if KERNEL_DIR="$kernel_dir" bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-nosoc.log" 2>&1; then
  fail "内核树没有 rk3528.dtsi 时本应失败"
fi
grep -q 'rk3528.dtsi' "$workdir/dts-nosoc.log" || fail "缺少 rk3528.dtsi 的报错信息不明确"
pass "内核缺少 RK3528 DTS 时错误信息明确"

# ---------------------------------------------------------------
# 5d/5e/5f. 自动发现内核树：现代两级布局、旧单级布局、都没有
#   （CI 里曾因只匹配旧布局而误报“没有准备好的内核树”）
# ---------------------------------------------------------------
write_full_dtsi() {
  {
    echo "/ {"
    echo "	soc: soc {"
    for label in $refs; do
      printf '\t\t%s: node-%s {\n\t\t\tstatus = "okay";\n\t\t};\n' "$label" "$label"
    done
    echo "	};"
    echo "};"
  } > "$1"
}

nested_kern_dts="$tree/build_dir/target-aarch64_generic_musl/linux-rockchip_armv8/linux-6.18.64/arch/arm64/boot/dts/rockchip"
mkdir -p "$nested_kern_dts"
write_full_dtsi "$nested_kern_dts/rk3528.dtsi"
bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-nested.log" 2>&1 \
  || { cat "$workdir/dts-nested.log"; fail "现代两级 build_dir 布局下自动发现内核树失败"; }
pass "自动发现内核树：现代两级布局"

write_full_dtsi "$kern_dts/rk3528.dtsi"
rm -rf "$tree/build_dir/target-aarch64_generic_musl"
bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-legacy.log" 2>&1 \
  || { cat "$workdir/dts-legacy.log"; fail "旧单级 build_dir 布局下自动发现内核树失败"; }
pass "自动发现内核树：旧单级布局"

rm -rf "$tree/build_dir"
if bash "$CHECK_SCRIPT" "$tree" > "$workdir/dts-none.log" 2>&1; then
  fail "没有内核树时本应失败"
fi
grep -q '现代布局' "$workdir/dts-none.log" || fail "找不到内核树时没有说明查找过的布局"
grep -q '旧布局' "$workdir/dts-none.log" || fail "找不到内核树时没有说明查找过的布局"
pass "找不到内核树时报错列出两种布局"

# ---------------------------------------------------------------
# 6. 板级文件完整性
# ---------------------------------------------------------------
board_dir="$PROJECT_DIR/board/m28c"
for f in \
  "$board_dir/kernel/base/dts/rk3528-mangopi-m28.dtsi" \
  "$board_dir/kernel/base/dts/rk3528-mangopi-m28c.dts" \
  "$board_dir/uboot/arch/arm/dts/rk3528-mangopi-m28.dtsi" \
  "$board_dir/uboot/arch/arm/dts/rk3528-mangopi-m28c.dts" \
  "$board_dir/uboot/arch/arm/dts/rk3528-mangopi-m28c-u-boot.dtsi" \
  "$board_dir/uboot/configs/mangopi-m28c-rk3528_defconfig"; do
  [ -f "$f" ] || fail "缺少板级文件: ${f#"$PROJECT_DIR"/}"
done

grep -q 'widora,mangopi-m28c' "$board_dir/kernel/base/dts/rk3528-mangopi-m28c.dts" \
  || fail "M28C DTS 的 compatible 不是 widora,mangopi-m28c"
grep -q 'cpu_fan_full' "$board_dir/kernel/base/dts/rk3528-mangopi-m28c.dts" \
  || fail "base DTS 缺少项目风扇曲线（cpu_fan_full）"
grep -q 'CONFIG_DEFAULT_DEVICE_TREE="rk3528-mangopi-m28c"' \
  "$board_dir/uboot/configs/mangopi-m28c-rk3528_defconfig" \
  || fail "U-Boot defconfig 的设备树名不是 rk3528-mangopi-m28c"
pass "板级文件齐全且内容一致"

printf '\n全部板级支持校验通过\n'
