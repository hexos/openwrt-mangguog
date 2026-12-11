# 风扇控制中心界面（Lua 控制器 + 单页 UI，取自 Widora MangoPi M87K 固件）
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-fancontrol
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=hexos
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-fancontrol
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=Fan control center
  DEPENDS:=+fancontrol +luci-compat +luci-lib-nixio +luci-lua-runtime +lua
endef

define Package/luci-app-fancontrol/description
 LuCI fan control center: silent / balanced / performance presets,
 draggable temperature-speed curve, manual duty control and live CPU temperature.
 Lua-based controller (works with luci-compat) so it needs lua + nixio.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/luci-app-fancontrol/install
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fancontrol.lua $(1)/usr/lib/lua/luci/controller/fancontrol.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/view/fancontrol
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/view/main.htm $(1)/usr/lib/lua/luci/view/fancontrol/main.htm
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fancontrol.css $(1)/www/luci-static/resources/view/fancontrol.css
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/i18n
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fancontrol.zh-cn.lmo $(1)/usr/lib/lua/luci/i18n/fancontrol.zh-cn.lmo
endef

$(eval $(call BuildPackage,luci-app-fancontrol))
