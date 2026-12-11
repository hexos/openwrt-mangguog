# M28C 温度显示：/sbin/tempinfo + rpcd ucode 对象 + 状态页 include
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-m28c-temp
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=hexos
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-m87x-temp
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=M87X temperature readout
  DEPENDS:=+luci-base +rpcd-mod-ucode +ucode-mod-fs
endef

define Package/luci-app-m87x-temp/description
 Adds a "Temperature" section to LuCI status page for Widora MangoPi M28C (RK3528).
 Reads the CPU thermal zone via /sbin/tempinfo and exposes it through a
 dedicated rpcd ucode object (object "m87x"), so no upstream luci file is patched.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/luci-app-m87x-temp/install
	$(INSTALL_DIR) $(1)/sbin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/tempinfo $(1)/sbin/tempinfo
	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/m28c.uc $(1)/usr/share/rpcd/ucode/m28c
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/acl.json $(1)/usr/share/rpcd/acl.d/luci-app-m28c-temp.json
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/status/include
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/11_temperature.js $(1)/www/luci-static/resources/view/status/include/11_temperature.js
endef

$(eval $(call BuildPackage,luci-app-m87x-temp))
