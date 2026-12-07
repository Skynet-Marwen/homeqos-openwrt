#!/bin/sh
# homeqos : survivre aux mises a niveau d'OpenWrt.
#   upgrade.sh setup    a chaque installation ou mise a jour du paquet (uci-defaults)
#   upgrade.sh remove   a la desinstallation
#
# 1. Crochet /etc/hotplug.d/iface/95-homeqos-restore, garde par la mise a niveau : sur un
#    firmware neuf, il reinstalle homeqos depuis son depot des que le reseau monte.
# 2. owut (mise a niveau assistee) : le serveur de construction public refuse les depots
#    externes. homeqos est donc retire de la liste a construire, les depots externes ne
#    sont pas envoyes, et un script de premier demarrage inclus dans le firmware remet le
#    depot, sa cle et le crochet. Seules les options vides sont touchees ; ce qui a ete
#    change est note dans homeqos.main.owut_set et annule a la desinstallation.
HOOK=/etc/hotplug.d/iface/95-homeqos-restore
FEED=/etc/apk/repositories.d/homeqos.list
KEY=/etc/apk/keys/homeqos.pem
FIRST=/etc/homeqos/owut-firstboot.sh
SHARE=/usr/share/homeqos
PKGS="homeqos luci-app-homeqos"
ASU=attendedsysupgrade

say() { logger -t homeqos "$*"; }
marked() { uci -q get homeqos.main.owut_set | tr ' ' '\n' | grep -qx "$1"; }
mark() { marked "$1" || uci -q add_list homeqos.main.owut_set="$1"; }

# une liste deja en double (versions 2.1.0-r1) est remise au propre
dedup_marks() {
	local m seen=' '
	for m in $(uci -q get homeqos.main.owut_set); do
		case "$seen" in *" $m "*) ;; *) seen="$seen$m " ;; esac
	done
	uci -q delete homeqos.main.owut_set
	for m in $seen; do
		uci -q add_list homeqos.main.owut_set="$m"
	done
}

write_firstboot() {
	mkdir -p "${FIRST%/*}"
	{
		echo '#!/bin/sh'
		echo '# Genere par homeqos (/usr/share/homeqos/upgrade.sh), inclus dans le firmware par owut.'
		echo '# Premier demarrage : remet le depot homeqos, sa cle et le crochet de reinstallation.'
		echo 'mkdir -p /etc/apk/keys /etc/apk/repositories.d /etc/hotplug.d/iface'
		echo "[ -s $KEY ] || cat > $KEY <<'HQ_FIN'"
		cat "$KEY"
		echo 'HQ_FIN'
		echo "[ -s $FEED ] || cat > $FEED <<'HQ_FIN'"
		cat "$FEED"
		echo 'HQ_FIN'
		echo "[ -s $HOOK ] || cat > $HOOK <<'HQ_FIN'"
		cat "$SHARE/restore.hotplug"
		echo 'HQ_FIN'
		echo 'exit 0'
	} > "$FIRST.tmp" && mv "$FIRST.tmp" "$FIRST"
}

owut_setup() {
	[ "$(uci -q get $ASU.owut)" = owut ] || return 0
	local cur p
	if [ -s "$FIRST" ]; then
		cur=$(uci -q get $ASU.owut.init_script)
		if [ -z "$cur" ]; then
			uci set $ASU.owut.init_script="$FIRST"
			mark init_script
		elif [ "$cur" != "$FIRST" ]; then
			say "owut a déjà un script de premier démarrage ($cur) : ajoute-y le contenu de $FIRST"
		fi
	fi
	cur=" $(uci -q get $ASU.owut.remove) "
	for p in $PKGS; do
		case "$cur" in *" $p "*) continue ;; esac
		uci add_list $ASU.owut.remove="$p" && mark "remove:$p"
	done
	if [ -z "$(uci -q get $ASU.owut.repositories_mode)" ]; then
		uci set $ASU.owut.repositories_mode=disable
		mark repositories_mode
	fi
	uci commit $ASU
}

owut_remove() {
	if [ "$(uci -q get $ASU.owut)" = owut ]; then
		marked init_script && [ "$(uci -q get $ASU.owut.init_script)" = "$FIRST" ] &&
			uci delete $ASU.owut.init_script
		for p in $PKGS; do
			marked "remove:$p" && uci -q del_list $ASU.owut.remove="$p"
		done
		marked repositories_mode && [ "$(uci -q get $ASU.owut.repositories_mode)" = disable ] &&
			uci delete $ASU.owut.repositories_mode
		uci commit $ASU
	fi
	uci -q delete homeqos.main.owut_set
	uci commit homeqos
}

case "$1" in
setup)
	dedup_marks
	mkdir -p "${HOOK%/*}"
	cp "$SHARE/restore.hotplug" "$HOOK.tmp" && mv "$HOOK.tmp" "$HOOK"
	if [ -s "$FEED" ] && [ -s "$KEY" ]; then
		write_firstboot
	else
		rm -f "$FIRST"
	fi
	owut_setup
	uci commit homeqos
	;;
remove)
	rm -f "$HOOK" "$FIRST"
	rmdir "${FIRST%/*}" 2>/dev/null
	owut_remove
	;;
*)
	echo "usage : $0 setup|remove" >&2
	exit 1
	;;
esac
exit 0
