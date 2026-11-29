#!/bin/bash
# Run from the Mac's Terminal session when the agent cannot access the login keychain.
# Signs the already-built candidate only. Does not install, launch, publish, export
# credentials, change keychain ACLs or change any application permissions.
set -euo pipefail
cd "$(dirname "$0")/.."

VERBA_INSTALLED=/Applications/Verba.app
VERBA_CANDIDATE="$PWD/dist/codex-candidate/Verba.app"
VERBA_SIGN_ID=195216E2543EA684BB17F2B3AFBA5FC6F663DFAC
VERBA_SIGN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
VERBA_SIGN_MODE="${1:-sign}"
case "$VERBA_SIGN_MODE" in sign|--prepare-only) ;; *) echo "Usage: $0 [--prepare-only]" >&2; exit 2 ;; esac
VERBA_SIGN_TMP=$(mktemp -d /tmp/verba-codex-sign.XXXXXX)
trap 'rm -rf "$VERBA_SIGN_TMP"' EXIT

for VERBA_TARGET in "$VERBA_INSTALLED" "$VERBA_CANDIDATE"; do
  [ -d "$VERBA_TARGET" ] || { echo "Missing app: $VERBA_TARGET" >&2; exit 1; }
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$VERBA_TARGET/Contents/Info.plist")" = com.agentik.verba ]
done
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$VERBA_CANDIDATE/Contents/Info.plist")" = 0.9.111 ]
codesign --verify --deep --strict "$VERBA_INSTALLED"
security find-identity -v -p codesigning "$VERBA_SIGN_KEYCHAIN" | /usr/bin/grep -Fq "$VERBA_SIGN_ID"

VERBA_REQUIREMENT=$(codesign -d -r- "$VERBA_INSTALLED" 2>/dev/null | sed -n 's/^designated => //p')
[ -n "$VERBA_REQUIREMENT" ]
codesign --verify --strict --test-requirement "=$VERBA_REQUIREMENT" "$VERBA_INSTALLED"

# The dependency is unchanged. Keep the installed, already-signed Sparkle build
# rather than asking the user to authorize six additional private-key operations.
VERBA_SPARKLE_INSTALLED="$VERBA_INSTALLED/Contents/Frameworks/Sparkle.framework"
VERBA_SPARKLE_CANDIDATE="$VERBA_CANDIDATE/Contents/Frameworks/Sparkle.framework"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$VERBA_SPARKLE_INSTALLED/Resources/Info.plist")" = \
  "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$VERBA_SPARKLE_CANDIDATE/Resources/Info.plist")" ]
ditto "$VERBA_SPARKLE_INSTALLED" "$VERBA_SPARKLE_CANDIDATE"
codesign --verify --deep --strict "$VERBA_SPARKLE_CANDIDATE"

codesign -d --entitlements :- "$VERBA_INSTALLED" > "$VERBA_SIGN_TMP/app.plist" 2>/dev/null
codesign -d --entitlements :- "$VERBA_INSTALLED/Contents/PlugIns/VerbaWidget.appex" > "$VERBA_SIGN_TMP/widget.plist" 2>/dev/null
plutil -lint "$VERBA_SIGN_TMP/app.plist" "$VERBA_SIGN_TMP/widget.plist"
if [ "$VERBA_SIGN_MODE" = --prepare-only ]; then
  echo "Preflight passed: candidate 0.9.111, matching Sparkle, original signing requirement and entitlements available. No signing or installation performed."
  exit 0
fi

echo "Signing Verba Codex 0.9.111. macOS may ask you to authorize use of the signing key."
codesign --force --options runtime --timestamp --keychain "$VERBA_SIGN_KEYCHAIN" \
  --sign "$VERBA_SIGN_ID" --entitlements "$VERBA_SIGN_TMP/widget.plist" \
  "$VERBA_CANDIDATE/Contents/PlugIns/VerbaWidget.appex"
codesign --force --options runtime --timestamp --keychain "$VERBA_SIGN_KEYCHAIN" \
  --sign "$VERBA_SIGN_ID" --entitlements "$VERBA_SIGN_TMP/app.plist" "$VERBA_CANDIDATE"
codesign --verify --deep --strict "$VERBA_CANDIDATE"
codesign --verify --strict --test-requirement "=$VERBA_REQUIREMENT" "$VERBA_CANDIDATE"

python3 - "$VERBA_INSTALLED" "$VERBA_CANDIDATE" <<'PY'
import hashlib
import json
import pathlib
import plistlib
import subprocess
import sys

original, candidate = map(pathlib.Path, sys.argv[1:])
for suffix in ['', 'Contents/PlugIns/VerbaWidget.appex']:
    def entitlements(app):
        raw = subprocess.check_output(['codesign', '-d', '--entitlements', ':-', str(app / suffix)], stderr=subprocess.DEVNULL)
        return plistlib.loads(raw)
    if entitlements(original) != entitlements(candidate):
        raise SystemExit('Entitlements differ from the installed app; do not install this candidate.')
receipt = {
    'version': '0.9.111',
    'candidate': str(candidate),
    'originalRequirementVerified': True,
    'originalEntitlementsVerified': True,
    'binarySHA256': hashlib.sha256((candidate / 'Contents/MacOS/Verba').read_bytes()).hexdigest(),
}
(candidate.parent / 'signature-verified.json').write_text(json.dumps(receipt, indent=2) + '\n')
print('Signature verified against the installed app. Candidate is ready for native verification; it has not been installed or launched.')
PY
