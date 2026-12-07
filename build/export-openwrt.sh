#!/bin/sh
# Prepare les arborescences a proposer aux depots officiels, a partir de package/ :
#   <sortie>/packages/net/homeqos/                  -> openwrt/packages
#   <sortie>/luci/applications/luci-app-homeqos/   -> openwrt/luci
#
#   sh build/export-openwrt.sh <dossier de sortie>
#
# Differences avec package/ :
#   - homeqos : sans tests/ (essais sur le routeur, restent sur GitHub) ;
#   - luci-app-homeqos : "include ../../luci.mk" (chemin du depot luci) et po/fr/homeqos.po
#     NON traduit : les traductions passent par Weblate, pas par la demande de fusion
#     (regle de openwrt/luci). La traduction francaise reste dans package/ pour le depot GitHub.
# Rien n'est envoye nulle part : ce script ne fait que copier dans <dossier de sortie>.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:?usage : sh build/export-openwrt.sh <dossier de sortie>}
PKG=$OUT/packages/net/homeqos
APP=$OUT/luci/applications/luci-app-homeqos

PY=
for p in ${PYTHON:-} python3 python py; do
	if [ -n "$p" ] && "$p" -c 'import sys; sys.exit(sys.version_info < (3, 6))' >/dev/null 2>&1; then
		PY=$p
		break
	fi
done
[ -n "$PY" ] || { echo "python 3 introuvable (PYTHON=... pour le preciser)" >&2; exit 1; }

rm -rf "$PKG" "$APP"
mkdir -p "$PKG" "$APP"

# ---- openwrt/packages : net/homeqos
cp "$ROOT/package/homeqos/Makefile" "$ROOT/package/homeqos/test-version.sh" "$PKG/"
cp -R "$ROOT/package/homeqos/files" "$PKG/"

# ---- openwrt/luci : applications/luci-app-homeqos
cp -R "$ROOT/package/luci-app-homeqos/htdocs" "$ROOT/package/luci-app-homeqos/root" "$APP/"
sed 's|^include \$(TOPDIR)/feeds/luci/luci.mk$|include ../../luci.mk|' \
	"$ROOT/package/luci-app-homeqos/Makefile" |
	sed '/^# In openwrt\/luci the line below/,/^# (build\/export-openwrt.sh rewrites it)/d' > "$APP/Makefile"
grep -qx 'include ../../luci.mk' "$APP/Makefile" || { echo "Makefile LuCI : include non reecrit" >&2; exit 1; }
mkdir -p "$APP/po/templates" "$APP/po/fr"
cp "$ROOT/package/luci-app-homeqos/po/templates/homeqos.pot" "$APP/po/templates/"
"$PY" "$ROOT/build/i18n.py" check "$APP/po/templates/homeqos.pot" "$ROOT/package/luci-app-homeqos/po/fr/homeqos.po" >/dev/null
"$PY" "$ROOT/build/i18n.py" blank "$APP/po/templates/homeqos.pot" fr "$APP/po/fr/homeqos.po"

# droits attendus dans les depots (git garde le bit x)
chmod 0755 "$PKG/test-version.sh" "$PKG/files/usr/sbin/homeqosd" "$PKG/files/etc/init.d/homeqos" \
	"$PKG/files/etc/uci-defaults/90-homeqos"

grep -n 'TODO before submitting' "$PKG/Makefile" "$APP/Makefile" >&2 &&
	echo "attention : PKG_MAINTAINER reste a remplir (nom et adresse reels)" >&2

find "$OUT/packages" "$OUT/luci" -type f | sort
