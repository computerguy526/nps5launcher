#!/bin/bash
# Builds "NPS5 Launcher.app" (executable nps5launcher) into build/ (or $OUT) (release, arm64): the SwiftPM binary, an Info.plist and AppIcon.icns rendered from our own artwork
# (Sources/NPS5Launcher/AppIcon.swift, through the binary's --render-icon). Unsigned: scripts/sign.sh signs it.
#   scripts/make_app.sh [--clean]     --clean removes .build afterwards (it is a few hundred MB)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; NAME="NPS5 Launcher"; EXE=nps5launcher; BID=com.nativeps5.nps5launcher
VERSION="$(git describe --tags --always 2>/dev/null || echo 0)"; SHORT="$(tr -d " \n" < VERSION)"
# no build-machine paths in the binary: map the source root, then strip the debug symbols
FLAGS=(-c release --arch arm64 -Xswiftc -file-prefix-map -Xswiftc "$ROOT=/src" -Xswiftc -debug-prefix-map -Xswiftc "$ROOT=/src")
swift build "${FLAGS[@]}" --product "$EXE"
BIN="$(swift build -c release --arch arm64 --show-bin-path)/$EXE"
OUTDIR="${OUT:-$ROOT/build}"; APP="$OUTDIR/$NAME.app"   # OUT=dir builds somewhere else (package.sh does: the copy in build/ may be open)
rm -rf "$APP"; mkdir -p "$OUTDIR"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"; strip -S -x "$APP/Contents/MacOS/$EXE"
ICONSET="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$ICONSET"
"$BIN" --render-icon "$ICONSET"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"
rm -rf "$(dirname "$ICONSET")"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$SHORT</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PL
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"
if [ "${1:-}" = --clean ]; then rm -rf "$ROOT/.build"; fi
echo "built: $APP ($(du -sh "$APP" | cut -f1)); sign it with scripts/sign.sh [IDENTITY]"
