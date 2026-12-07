#!/bin/sh
# Construit le depot apk (feed) de homeqos, a publier tel quel (GitHub Pages) :
#   packages.adb  index signe (apk mkndx), lu par apk sur le routeur
#   index.json    liste nom -> version, lue par owut (mise a niveau assistee)
#   homeqos.pem   cle publique a copier dans /etc/apk/keys/ du routeur
#   *.apk         les paquets
# A lancer avec apk-tools >= 3 (apk mkndx), par exemple dans le conteneur SSH de Home Assistant.
#
#   sh mkfeed.sh <dossier du feed> <cle-privee.pem> <cle-publique.pem> <paquet.apk>...
set -eu

FEED=$1
KEY=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
PUB=$3
shift 3

mkdir -p "$FEED"
rm -f "$FEED"/*.apk "$FEED/packages.adb" "$FEED/index.json"
for f in "$@"; do
	cp "$f" "$FEED/"
done
cp "$PUB" "$FEED/homeqos.pem"

( cd "$FEED" && apk mkndx --allow-untrusted --sign-key "$KEY" \
	--description "homeqos $(date -u +%Y-%m-%d)" --output packages.adb ./*.apk )

# index.json au format des depots OpenWrt : { version, architecture, packages: { nom: version } }
{
	printf '{\n\t"version": 2,\n\t"architecture": "noarch",\n\t"packages": {\n'
	first=1
	for f in "$FEED"/*.apk; do
		b=$(basename "$f" .apk)
		name=$(echo "$b" | sed -E 's/^(.*)-([0-9][^-]*-r[0-9]+)$/\1/')
		ver=$(echo "$b" | sed -E 's/^(.*)-([0-9][^-]*-r[0-9]+)$/\2/')
		[ $first = 1 ] || printf ',\n'
		printf '\t\t"%s": "%s"' "$name" "$ver"
		first=0
	done
	printf '\n\t}\n}\n'
} > "$FEED/index.json"

# GitHub Pages : servir les fichiers tels quels
: > "$FEED/.nojekyll"
cat > "$FEED/index.html" <<'EOF'
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Dépôt apk homeqos</title>
<style>body{font:16px/1.5 system-ui,sans-serif;max-width:46rem;margin:2rem auto;padding:0 1rem}code,pre{background:#f2f2f2;border-radius:4px;padding:.1rem .3rem}pre{padding:.8rem;overflow-x:auto}</style>
</head><body>
<h1>Dépôt apk homeqos (OpenWrt 25 et plus)</h1>
<p>Dépôt de paquets pour <code>apk</code>. Installation, réglages et explications : voir le dépôt GitHub
<a href="https://github.com/Skynet-Marwen/homeqos-openwrt">Skynet-Marwen/homeqos-openwrt</a>.</p>
<pre>wget -O /etc/apk/keys/homeqos.pem https://skynet-marwen.github.io/homeqos-openwrt/homeqos.pem
echo https://skynet-marwen.github.io/homeqos-openwrt/packages.adb &gt; /etc/apk/repositories.d/homeqos.list
apk update &amp;&amp; apk add luci-app-homeqos</pre>
<p>Fichiers : <a href="packages.adb">packages.adb</a> · <a href="index.json">index.json</a> · <a href="homeqos.pem">homeqos.pem</a></p>
</body></html>
EOF

ls -la "$FEED"
cat "$FEED/index.json"
