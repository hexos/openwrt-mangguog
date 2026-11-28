# SPDX-License-Identifier: GPL-2.0-only
#
# Widora MangoPi M28C（RK3528）U-Boot 变体。
#
# scripts/apply-board-support.sh 会把本文件内容插入到
# package/boot/uboot-rockchip/Makefile 末尾的“BuildPackage/U-Boot 求值语句”之前。
#
# 1) UBOOT_TARGETS 追加 mangopi-m28c-rk3528 变体；
# 2) U-Boot/mangopi-m28c-rk3528 沿用上游 U-Boot/rk3528/Default
#    （ATF / DDR TPL 由上游决定，随 OpenWrt 版本自动跟随）；
# 3) Build/Prepare 钩子把 board-support/ 里的板级 DTS 与 defconfig
#    （由 board/m28c/uboot/ 复制而来）注入 U-Boot 源码树。
#
# 上游 U-Boot 尚未包含 MangoPi M28C 板级支持，因此这里采用
# “先在包内落地文件、再让 U-Boot 源码树吃到这些文件”的做法，
# 与上游用 patches/ 添加板级 DTS 的方式等价，但不会因为上游
# 改行导致补丁 fuzz/失败。

UBOOT_TARGETS += mangopi-m28c-rk3528

define U-Boot/mangopi-m28c-rk3528
  $(U-Boot/rk3528/Default)
  NAME:=MangoPi M28C
  BUILD_DEVICES:= \
    widora_mangopi-m28c
endef

define Build/Prepare
	$(call Build/Prepare/Default)
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/arch/arm/dts
	$(CP) $(CURDIR)/board-support/arch/arm/dts/* $(PKG_BUILD_DIR)/arch/arm/dts/
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/configs
	$(CP) $(CURDIR)/board-support/configs/* $(PKG_BUILD_DIR)/configs/
endef
