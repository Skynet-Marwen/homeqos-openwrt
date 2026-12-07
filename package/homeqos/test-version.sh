#!/bin/sh
# Used by the openwrt/packages CI instead of its generic version check:
# homeqosd is a daemon, so it is only asked for its version here.

case "$PKG_NAME" in
homeqos)
	/usr/sbin/homeqosd --version | grep -F "$PKG_VERSION"
	;;
*)
	echo "Untested package: $PKG_NAME" >&2
	exit 1
	;;
esac
