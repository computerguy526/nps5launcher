#!/bin/bash
# Signs build/NPS5 Launcher.app by hand (you choose the identity) and prints the verification.
#   scripts/sign.sh                      ad hoc (-): runs on this Mac; Gatekeeper rejects it on others (spctl says so)
#   scripts/sign.sh "Developer ID Application: NAME (TEAMID)" [--hardened]
#   scripts/sign.sh - --hardened         hardened runtime with an ad-hoc signature (for testing the runtime flags)
#   APP=/path/to/Other.app scripts/sign.sh ...   another copy of the app
# Identities on this Mac: security find-identity -v -p codesigning
# Notarisation (Developer ID only) is a separate step: ditto -c -k --keepParent "$APP" app.zip; xcrun notarytool submit app.zip --keychain-profile P --wait; xcrun stapler staple "$APP"
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${APP:-$PWD/build/NPS5 Launcher.app}"
ID="${1:--}"; HARD=0
for a in "${@:2}"; do case "$a" in --hardened) HARD=1;; *) echo "sign: unknown option $a" >&2; exit 2;; esac; done
[ -d "$APP" ] || { echo "sign: no app at $APP (scripts/make_app.sh first)" >&2; exit 1; }
OPTS=(--force --sign "$ID")
[ "$HARD" = 1 ] && OPTS+=(--options runtime)
[ "$ID" != - ] && OPTS+=(--timestamp)
xattr -cr "$APP"
codesign "${OPTS[@]}" "$APP"
echo "== codesign --verify"
codesign --verify --strict --verbose=2 "$APP"
codesign -dvv "$APP" 2>&1 | grep -E '^(Identifier|Authority|Signature|TeamIdentifier|Runtime Version|CodeDirectory|flags)' || true
codesign -d --verbose=1 "$APP" 2>&1 | grep -o 'flags=[^ ]*' || true
echo "== spctl --assess (Gatekeeper; an ad-hoc or not-notarised app is rejected here, that is expected)"
spctl --assess --type execute --verbose=2 "$APP" 2>&1 || true
