include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI support for homeqos
LUCI_DESCRIPTION:=Dashboard and settings for homeqos, an anti-bufferbloat QoS for variable-rate (4G/5G) links
LUCI_DEPENDS:=+luci-base +homeqos
LUCI_PKGARCH:=all

# TODO before submitting to openwrt/luci: real name and real e-mail address
# (a GitHub noreply address is refused), e.g.
# PKG_MAINTAINER:=Firstname Lastname <name@example.org>
PKG_LICENSE:=GPL-2.0-only

# In openwrt/luci the line below becomes "include ../../luci.mk"
# (build/export-openwrt.sh rewrites it); here the app is built from its own feed.
include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
