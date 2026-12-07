#
# luci-app-homeqos — tableau de bord et reglages de homeqos.
# Format feed LuCI : a placer dans un feed (package/luci-app-homeqos) a cote du feed luci.
#
include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI dashboard and settings for homeqos
LUCI_DEPENDS:=+luci-base +homeqos
LUCI_PKGARCH:=all

PKG_VERSION:=2.1.0
PKG_RELEASE:=2
PKG_LICENSE:=GPL-2.0-only

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
