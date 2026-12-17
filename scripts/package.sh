#!/bin/bash
# Packages nps5launcher for the player: dist/nps5launcher-<ver>-for-nativeps5-v2.0.zip with the ad-hoc signed app, "READ ME FIRST.txt",
# compat.json (the declared base: `nps5launcher --compat`) and SHA256SUMS. Builds in dist/.stage, never touches build/ (an open copy stays as it is).
#   scripts/package.sh [--with-bundler]     --with-bundler adds bundler/ (the bundle builder: scripts, play, patches, T5 setup; no tests, no libs) to the zip
# Developer ID signing + notarisation are manual, see "READ ME FIRST (maintainers)" in docs/release.md; this script never signs with an identity.
set -euo pipefail
cd "$(dirname "$0")/.."
WITH_BUNDLER=0; for a in "$@"; do case "$a" in --with-bundler) WITH_BUNDLER=1;; *) echo "package: unknown option $a" >&2; exit 2;; esac; done
ROOT="$PWD"; VER="$(tr -d ' \n' < VERSION)"
BASE="$(OUT=/dev/null; sed -n 's/.*baseMax: "\([^"]*\)".*/\1/p' Sources/LauncherCore/Compat.swift | head -1)"
TAG="$(echo "$BASE" | sed 's/ .*//')"           # v2.0
STAGE="$ROOT/dist/.stage"; NAME="nps5launcher-$VER-for-nativeps5-$TAG"
rm -rf "$STAGE"; mkdir -p "$STAGE/$NAME"
OUT="$STAGE" "$ROOT/scripts/make_app.sh" >/dev/null
APP="$STAGE/NPS5 Launcher.app"
APP="$APP" "$ROOT/scripts/sign.sh" - >"$STAGE/sign.log" 2>&1 || { cat "$STAGE/sign.log"; exit 1; }
codesign --verify --strict "$APP"
cp -R "$APP" "$STAGE/$NAME/"
"$APP/Contents/MacOS/nps5launcher" --compat > "$STAGE/$NAME/compat.json"
sed "s/@VERSION@/$VER/g; s/@BASE@/$BASE/g" "$ROOT/docs/READ-ME-FIRST.txt" > "$STAGE/$NAME/READ ME FIRST.txt"
[ "$WITH_BUNDLER" = 1 ] && rsync -a --exclude tests --exclude '*.bak*' --exclude '*.new' "$ROOT/bundler/" "$STAGE/$NAME/bundler/"
( cd "$STAGE/$NAME" && find . -type f ! -name SHA256SUMS | sort | while read -r f; do shasum -a 256 "$f"; done > SHA256SUMS )
ZIP="$ROOT/dist/$NAME.zip"; rm -f "$ZIP.new"
( cd "$STAGE" && ditto -c -k --keepParent "$NAME" "$ZIP.new" )
mv -f "$ZIP.new" "$ZIP"   # atomic: a reader of dist/ never sees a half-written zip
rm -rf "$STAGE"
echo "$ZIP"; ls -l "$ZIP" | awk '{print $5" bytes"}'; shasum -a 256 "$ZIP"
