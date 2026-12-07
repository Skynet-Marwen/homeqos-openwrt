#!/bin/sh
# Essai sur le routeur : appelle l'objet ubus homeqos comme le fait LuCI (JSON-RPC sur
# HTTP /ubus, qui ajoute ubus_rpc_session aux arguments). Lance un uhttpd temporaire sur
# la boucle locale (sans TLS) et une session de 2 minutes, detruits a la fin.
#
#   sh test_ubus_http.sh [objet]     (defaut : homeqos)
OBJ=${1:-homeqos}
PORT=8081
FAIL=0

uhttpd -f -p 127.0.0.1:$PORT -u /ubus -h /www >/dev/null 2>&1 &
UP=$!
trap 'kill $UP 2>/dev/null; [ -n "$SID" ] && ubus call session destroy "{\"ubus_rpc_session\":\"$SID\"}" >/dev/null 2>&1' EXIT
sleep 1

SID=$(ubus call session create '{"timeout":120}' | jsonfilter -e '@.ubus_rpc_session')
ubus call session grant "{\"ubus_rpc_session\":\"$SID\",\"scope\":\"ubus\",\"objects\":[[\"$OBJ\",\"*\"]]}" >/dev/null

call() {
	wget -qO- --header 'Content-Type: application/json' \
		--post-data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"call\",\"params\":[\"$SID\",\"$OBJ\",\"$1\",$2]}" \
		http://127.0.0.1:$PORT/ubus
}

for m in status history devices events; do
	r=$(call $m '{}')
	case "$r" in
		*'"result":[0,'*) echo "OK     $m" ;;
		*) echo "ECHEC  $m : $r"; FAIL=1 ;;
	esac
done
r=$(call history '{"since":1}')
case "$r" in
	*'"result":[0,'*) echo "OK     history {since}" ;;
	*) echo "ECHEC  history {since} : $r"; FAIL=1 ;;
esac

[ $FAIL = 0 ] && echo "tous les appels LuCI repondent" || echo "au moins un appel refuse : l'interface afficherait « Service arrêté »"
exit $FAIL
