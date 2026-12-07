#!/bin/sh
# Publie le depot apk (dossier produit par mkfeed.sh) sur la branche gh-pages :
# GitHub Pages le sert ensuite a https://<compte>.github.io/<depot>/packages.adb
#
#   sh build/publier-feed.sh <dossier du feed> [message de commit]
set -eu

FEED=$(cd "$1" && pwd)
MSG=${2:-"Depot apk : $(cd "$FEED" && ls *.apk | tr '\n' ' ')"}
ROOT=$(git rev-parse --show-toplevel)
WT=$(mktemp -d)
trap 'git -C "$ROOT" worktree remove --force "$WT" >/dev/null 2>&1 || true; rm -rf "$WT"' EXIT

if git -C "$ROOT" ls-remote --exit-code --heads origin gh-pages >/dev/null 2>&1; then
	git -C "$ROOT" fetch -q origin gh-pages
	git -C "$ROOT" worktree add -q -B gh-pages "$WT" origin/gh-pages
else
	git -C "$ROOT" worktree add -q --orphan -b gh-pages "$WT"
fi

# la branche ne contient que le depot du moment (les anciennes versions restent dans l'historique)
find "$WT" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
cp -a "$FEED"/. "$WT"/
git -C "$WT" add -A
if git -C "$WT" diff --cached --quiet; then
	echo "rien de nouveau a publier"
	exit 0
fi
git -C "$WT" commit -q -m "$MSG"
git -C "$WT" push -q origin gh-pages
echo "publie sur gh-pages : $MSG"
