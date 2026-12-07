include $(TOPDIR)/rules.mk

PKG_NAME:=homeqos
PKG_VERSION:=2.3.0
PKG_RELEASE:=1

# TODO before submitting to openwrt/packages: real name and real e-mail address
# (a GitHub noreply address is refused), e.g.
# PKG_MAINTAINER:=Firstname Lastname <name@example.org>
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/homeqos
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Anti-bufferbloat QoS for variable-rate (4G/5G) links
  URL:=https://github.com/Skynet-Marwen/homeqos-openwrt
  DEPENDS:=+ucode +ucode-mod-fs +ucode-mod-io +ucode-mod-log +ucode-mod-uci \
	+ucode-mod-ubus +ucode-mod-uloop +fping +tc +kmod-sched-core +nftables-json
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
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/homeqosd $(1)/usr/sbin/
	$(INSTALL_DIR) $(1)/usr/share/ucode/homeqos
	$(INSTALL_DATA) ./files/usr/share/ucode/homeqos/*.uc $(1)/usr/share/ucode/homeqos/
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/homeqos $(1)/etc/init.d/
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/homeqos $(1)/etc/config/
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/90-homeqos $(1)/etc/uci-defaults/
endef

define Package/homeqos/postinst
#!/bin/sh
# on upgrade, restart the daemon so that it loads the new ucode modules
# (procd only restarts an instance whose command line changed)
if [ -z "$${IPKG_INSTROOT}" ] && [ "$${PKG_UPGRADE}" = 1 ]; then
	/etc/init.d/homeqos enabled && /etc/init.d/homeqos restart
fi
exit 0
endef

$(eval $(call BuildPackage,homeqos))
