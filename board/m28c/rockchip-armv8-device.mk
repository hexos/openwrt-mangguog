# SPDX-License-Identifier: GPL-2.0-only
#
# Widora MangoPi M28C（RK3528）设备定义。
#
# 上游 openwrt/openwrt 目前只带了 RK3528 的 SoC 模板（Device/rk3528）以及
# HINLINK H28K、Radxa E20C、Radxa ROCK 2A/2F 等设备，没有 MangoPi M28C。
# scripts/apply-board-support.sh 会把本文件内容追加到
# target/linux/rockchip/image/armv8.mk 末尾。
#
# 说明：
# - DEVICE_DTS 默认值按 image/Makefile 的规则会推导成 rk3528-mangopi-m28c，
#   这里显式写出，避免上游修改推导规则后静默漂移。
# - UBOOT_DEVICE_NAME 必须与 package/boot/uboot-rockchip/Makefile 里的
#   U-Boot/mangopi-m28c-rk3528 变体名一致（见 uboot-rockchip-device.mk）。
# - Wi-Fi（kmod-aic8800-sdio）与 wpad-openssl 放在 profiles/m28c/packages.txt，
#   不放这里：这样即使临时关掉 AIC8800 驱动，设备定义本身仍然可用。

define Device/widora_mangopi-m28c
  $(Device/rk3528)
  DEVICE_VENDOR := Widora
  DEVICE_MODEL := MangoPi M28C
  DEVICE_DTS := rk3528-mangopi-m28c
  UBOOT_DEVICE_NAME := mangopi-m28c-rk3528
  DEVICE_PACKAGES := kmod-hwmon-pwmfan
endef
TARGET_DEVICES += widora_mangopi-m28c
