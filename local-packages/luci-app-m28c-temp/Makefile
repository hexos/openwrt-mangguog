# M28C 温度显示：/sbin/tempinfo + rpcd shell 插件 + 状态页 include
#
# 用 rpcd 的 shell 插件（/usr/libexec/rpcd/m28c）而不是 ucode 插件：
# ucode 插件要额外依赖 rpcd-mod-ucode 与 ucode-mod-fs，这两个包在部分 feed
# 组合里不存在，缺任何一个都会让本包被 Kconfig 静默丢弃，构建拖到「生成
# .config 配置」阶段才报错。shell 插件只依赖 rpcd（base system 必备）。
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-m28c-temp
PKG_VERSION:=1.0
PKG_RELEASE:=2
PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=hexos
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-m28c-temp
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=M28C (RK3528) temperature readout
  DEPENDS:=+luci-base +rpcd
endef

define Package/luci-app-m28c-temp/description
 Adds a "Temperature" section to LuCI status page for Widora MangoPi M28C (RK3528).
 Reads the CPU thermal zone via /sbin/tempinfo and exposes it through a
 dedicated rpcd shell plugin (ubus object "m28c"), so no upstream luci file is patched.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/luci-app-m28c-temp/install
	$(INSTALL_DIR) $(1)/sbin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/tempinfo $(1)/sbin/tempinfo
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rpcd-m28c $(1)/usr/libexec/rpcd/m28c
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/acl.json $(1)/usr/share/rpcd/acl.d/luci-app-m28c-temp.json
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/status/include
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/11_temperature.js $(1)/www/luci-static/resources/view/status/include/11_temperature.js
endef

$(eval $(call BuildPackage,luci-app-m28c-temp))
