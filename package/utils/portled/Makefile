include $(TOPDIR)/rules.mk

PKG_NAME:=portled
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-3.0-only

include $(INCLUDE_DIR)/package.mk

define Package/portled
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=Ethernet port LED (green/amber) controller
endef

define Package/portled/description
  Command line tool and boot-time service to control the green and
  amber Ethernet port LEDs exposed via the sysfs LED class
  (e.g. stmmac-0:01:amber:wan on Photonicat 2).
endef

define Package/portled/conffiles
/etc/config/portled
endef

define Build/Compile
endef

define Package/portled/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/portled.sh $(1)/usr/sbin/portled
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/portled.init $(1)/etc/init.d/portled
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/portled.conf $(1)/etc/config/portled
endef

$(eval $(call BuildPackage,portled))
