# Releasing nps5launcher

Version: `VERSION` (own numbering, start 1.0.0). Base it is made for: `Compat.current` in `Sources/LauncherCore/Compat.swift` (min/max nativeps5 version and
the bundle ids = first 16 hex of `shasum VERSION.txt` of the base bundle, the same id `play --pack` writes). New base release: edit the record, `swift test`, bump VERSION, `scripts/package.sh`.
The nativeps5 bundle is never edited; the launcher ships on its own.

    swift test
    scripts/package.sh          # -> dist/nps5launcher-<ver>-for-nativeps5-v2.0.zip (ad-hoc signed)

## Developer ID signing and notarisation (manual; the scripts never do this)

    security find-identity -v -p codesigning
    APP="dist/NPS5 Launcher.app"   # unzip the package, or build with OUT=dist scripts/make_app.sh
    codesign --force --options runtime --timestamp --sign "Developer ID Application: NAME (TEAMID)" "$APP"
    ditto -c -k --keepParent "$APP" app.zip
    xcrun notarytool submit app.zip --keychain-profile PROFILE --wait
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose=2 "$APP"
    # then re-zip with READ ME FIRST.txt, compat.json and a fresh SHA256SUMS; the right-click > Open step can be dropped from the READ ME.
