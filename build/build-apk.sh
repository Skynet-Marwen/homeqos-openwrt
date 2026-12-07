#!/bin/sh
# Construit homeqos et luci-app-homeqos au format apk (OpenWrt 25.x) sans SDK.
# A lancer sur une machine qui a apk-tools >= 3 (apk mkpkg), par exemple le
# conteneur SSH de Home Assistant (Alpine 3.24).
#
#   sh build-apk.sh <dossier package/> <cle-privee.pem> <dossier de sortie>
#
# Reproduit ce que fait le SDK OpenWrt : arborescence, droits, listes
# /lib/apk/packages/<paquet>.{list,conffiles,conffiles_static} et scripts
# post-install / post-upgrade / pre-deinstall appelant default_postinst/default_prerm.
set -eu

SRC=$(cd "$1" && pwd)
KEY=$2
OUT=$3
VERSION=2.1.0-r2
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

scripts() {
	# $1 = paquet, $2 = dossier des scripts, $3 = supplement post-install, $4 = supplement pre-deinstall
	local p=$1 d=$2 extra=${3:-} extra_rm=${4:-}
	mkdir -p "$d"
	cat > "$d/post-install" <<EOF
#!/bin/sh
[ "\${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s \${IPKG_INSTROOT}/lib/functions.sh ] || exit 0
. \${IPKG_INSTROOT}/lib/functions.sh
export root="\${IPKG_INSTROOT}"
export pkgname="$p"
add_group_and_user
default_postinst
$extra
EOF
	{ echo '#!/bin/sh'; echo 'export PKG_UPGRADE=1'; tail -n +2 "$d/post-install"; } > "$d/post-upgrade"
	cat > "$d/pre-deinstall" <<EOF
#!/bin/sh
[ -s \${IPKG_INSTROOT}/lib/functions.sh ] || exit 0
. \${IPKG_INSTROOT}/lib/functions.sh
export root="\${IPKG_INSTROOT}"
export pkgname="$p"
default_prerm
$extra_rm
EOF
}

meta() {
	# $1 = racine, $2 = paquet, $3 = conffiles (un par ligne, peut etre vide)
	local r=$1 p=$2 conf=$3
	mkdir -p "$r/lib/apk/packages"
	( cd "$r" && find . -type f ! -path './lib/apk/packages/*' | sed 's|^\.||' | sort ) > "$r/lib/apk/packages/$p.list"
	if [ -n "$conf" ]; then
		printf '%s\n' "$conf" > "$r/lib/apk/packages/$p.conffiles"
		: > "$r/lib/apk/packages/$p.conffiles_static"
		for f in $conf; do
			echo "$f $(sha256sum "$r$f" | cut -d' ' -f1)" >> "$r/lib/apk/packages/$p.conffiles_static"
		done
	fi
}

mkpkg() {
	# $1 = racine, $2 = scripts, $3 = nom, $4 = description, $5 = dependances
	apk mkpkg \
		--info "name:$3" \
		--info "version:$VERSION" \
		--info "description:$4" \
		--info "arch:noarch" \
		--info "license:GPL-2.0-only" \
		--info "origin:homeqos" \
		--info "url:https://openwrt.org" \
		--info "depends:$5" \
		--info "provides:$3-any" \
		--script "post-install:$2/post-install" \
		--script "post-upgrade:$2/post-upgrade" \
		--script "pre-deinstall:$2/pre-deinstall" \
		--files "$1" \
		--sign-key "$KEY" \
		--output "$OUT/$3-$VERSION.apk"
	echo "construit : $OUT/$3-$VERSION.apk"
}

# ---------------- homeqos ----------------
R=$WORK/homeqos
F=$SRC/homeqos/files
install -d "$R/usr/sbin" "$R/usr/share/ucode/homeqos" "$R/usr/share/homeqos" "$R/etc/init.d" "$R/etc/config" 	"$R/etc/uci-defaults" "$R/lib/upgrade/keep.d"
install -m 0755 "$F/usr/sbin/homeqosd" "$R/usr/sbin/"
install -m 0644 "$F"/usr/share/ucode/homeqos/*.uc "$R/usr/share/ucode/homeqos/"
install -m 0755 "$F"/usr/share/homeqos/* "$R/usr/share/homeqos/"
install -m 0755 "$F/etc/init.d/homeqos" "$R/etc/init.d/"
install -m 0600 "$F/etc/config/homeqos" "$R/etc/config/"
install -m 0755 "$F"/etc/uci-defaults/* "$R/etc/uci-defaults/"
install -m 0644 "$F/lib/upgrade/keep.d/homeqos" "$R/lib/upgrade/keep.d/"
meta "$R" homeqos "/etc/config/homeqos"
scripts homeqos "$WORK/s-homeqos" '[ -z "${IPKG_INSTROOT}" ] && [ "${PKG_UPGRADE}" = 1 ] && /etc/init.d/homeqos enabled && /etc/init.d/homeqos restart
exit 0' '[ -n "${IPKG_INSTROOT}" ] || sh /usr/share/homeqos/upgrade.sh remove
exit 0'
mkpkg "$R" "$WORK/s-homeqos" homeqos \
	"Anti-saturation QoS for variable (4G/5G) links: open by default, per-direction one-way-delay clamp, EN-DC bursts" \
	"libc ucode ucode-mod-fs ucode-mod-io ucode-mod-log ucode-mod-uci ucode-mod-ubus ucode-mod-uloop fping tc kmod-sched-core nftables"

# ---------------- luci-app-homeqos ----------------
R=$WORK/luci
L=$SRC/luci-app-homeqos
install -d "$R/www/luci-static/resources/view/homeqos" "$R/www/luci-static/resources/homeqos" \
	"$R/usr/share/luci/menu.d" "$R/usr/share/rpcd/acl.d"
install -m 0644 "$L"/htdocs/luci-static/resources/view/homeqos/*.js "$R/www/luci-static/resources/view/homeqos/"
install -m 0644 "$L"/htdocs/luci-static/resources/homeqos/*.css "$R/www/luci-static/resources/homeqos/"
install -m 0644 "$L/root/usr/share/luci/menu.d/luci-app-homeqos.json" "$R/usr/share/luci/menu.d/"
install -m 0644 "$L/root/usr/share/rpcd/acl.d/luci-app-homeqos.json" "$R/usr/share/rpcd/acl.d/"
meta "$R" luci-app-homeqos ""
scripts luci-app-homeqos "$WORK/s-luci" '[ -n "${IPKG_INSTROOT}" ] || { rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload 2>/dev/null
	exit 0
}'
mkpkg "$R" "$WORK/s-luci" luci-app-homeqos \
	"LuCI dashboard and settings for homeqos" \
	"libc luci-base homeqos"
