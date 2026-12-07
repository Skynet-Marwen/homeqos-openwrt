#
# homeqos — anti-saturation du lien Internet (box 4G/5G), ouvert par defaut.
# Format feed OpenWrt : a placer dans un feed (package/homeqos) et construire avec le SDK.
# Hors SDK : build/build-apk.sh (apk mkpkg).
#
include $(TOPDIR)/rules.mk

PKG_NAME:=homeqos
PKG_VERSION:=2.1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/homeqos
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Anti-saturation QoS for variable (4G/5G) links
  DEPENDS:=+ucode +ucode-mod-fs +ucode-mod-io +ucode-mod-log +ucode-mod-uci \
	+ucode-mod-ubus +ucode-mod-uloop +fping +tc-tiny +kmod-sched-core +nftables-json
  PKGARCH:=all
endef

define Package/homeqos/description
 Open-by-default traffic shaper for links whose capacity varies (4G/5G, EN-DC).
 Each direction stays unshaped until its own one-way delay (ICMP timestamps)
 rises with real traffic; only then a clamp is applied, tracking the recent peak,
 allowing bursts so that the modem can switch to 5G, and lifted as soon as demand
 drops. While clamped, HTB + fq_codel share the line by service and device tier.
endef

define Package/homeqos/conffiles
/etc/config/homeqos
endef

define Build/Compile
endef

define Package/homeqos/install
	$(INSTALL_DIR) $(1)/usr/sbin $(1)/usr/share/ucode/homeqos $(1)/usr/share/homeqos
	$(INSTALL_DIR) $(1)/etc/init.d $(1)/etc/config $(1)/etc/uci-defaults $(1)/lib/upgrade/keep.d
	$(INSTALL_BIN) ./files/usr/sbin/homeqosd $(1)/usr/sbin/
	$(INSTALL_DATA) ./files/usr/share/ucode/homeqos/*.uc $(1)/usr/share/ucode/homeqos/
	$(INSTALL_BIN) ./files/usr/share/homeqos/* $(1)/usr/share/homeqos/
	$(INSTALL_BIN) ./files/etc/init.d/homeqos $(1)/etc/init.d/
	$(INSTALL_CONF) ./files/etc/config/homeqos $(1)/etc/config/
	$(INSTALL_BIN) ./files/etc/uci-defaults/* $(1)/etc/uci-defaults/
	$(INSTALL_DATA) ./files/lib/upgrade/keep.d/homeqos $(1)/lib/upgrade/keep.d/
endef

define Package/homeqos/postinst
#!/bin/sh
# mise a jour : relancer le demon pour charger le nouveau code
if [ -z "$${IPKG_INSTROOT}" ] && [ "$${PKG_UPGRADE}" = 1 ]; then
	/etc/init.d/homeqos enabled && /etc/init.d/homeqos restart
fi
exit 0
endef

define Package/homeqos/prerm
#!/bin/sh
# desinstallation : retirer le crochet de reinstallation et les reglages owut ajoutes
[ -n "$${IPKG_INSTROOT}" ] || sh /usr/share/homeqos/upgrade.sh remove
exit 0
endef

$(eval $(call BuildPackage,homeqos))
