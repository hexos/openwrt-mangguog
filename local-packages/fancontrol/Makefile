# 用户态 PWM 风扇控制守护进程（预编译 aarch64，取自 Widora MangoPi M28C 固件）
#
# 该守护进程自行探测 /sys/devices/platform/pwm-fan/hwmon/hwmon*/pwm1 与
# /sys/class/thermal/thermal_zone*/temp，并把实际路径 uci set 回 /etc/config/fancontrol，
# 因此在 M28C（主线 pwm-fan + cpu-thermal）上无需改代码即可工作。
include $(TOPDIR)/rules.mk

PKG_NAME:=fancontrol
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=hexos

include $(INCLUDE_DIR)/package.mk

define Package/fancontrol
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=PWM fan controller daemon (prebuilt)
  DEPENDS:=+kmod-hwmon-pwmfan
endef

define Package/fancontrol/description
 Userspace PWM fan controller for Widora MangoPi M28C.
 Reads the CPU thermal zone and drives /sys/.../pwm1 following a
 user-configurable temperature/speed curve (silent / balanced / performance).
endef

define Package/fancontrol/conffiles
/etc/config/fancontrol
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/fancontrol/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/fancontrol $(1)/usr/bin/fancontrol
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/fancontrol.init $(1)/etc/init.d/fancontrol
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(PKG_BUILD_DIR)/fancontrol.config $(1)/etc/config/fancontrol
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/99-fancontrol-paths $(1)/etc/uci-defaults/99-fancontrol-paths
endef

$(eval $(call BuildPackage,fancontrol))
