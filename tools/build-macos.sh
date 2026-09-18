#!/bin/zsh
# Build the macOS app with the Rust engine embedded.
#
#   tools/build-macos.sh
#
# Output: app/build/macos/Build/Products/Release/SpaceSyntaxApp.app
#
# The engine ships as a dylib in Contents/Frameworks (engine.dart looks there
# first). Re-signing preserves the entitlements Xcode baked in — the sandbox
# is ON deliberately, so the app gets an iOS-like container and every storage
# path in the Dart code works unchanged.
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

echo "== engine (host dylib)"
cd core && ~/.cargo/bin/cargo build --release -p ss-ffi
cd "$ROOT"
DYLIB=core/target/release/libss_ffi.dylib

# ship gate, same nine entry points as iOS
GATE=$(nm -gU "$DYLIB" | grep -cE "_ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)")
[ "$GATE" = "9" ] || { echo "GATE FAILED: $GATE/9 engine symbols in dylib"; exit 1; }
echo "   gate: $GATE/9"

echo "== app"
cd app && ~/dev/flutter/bin/flutter build macos --release
APP=build/macos/Build/Products/Release/SpaceSyntaxApp.app

echo "== embed engine + provisioning, sign with Developer ID"
# Developer ID signing (level-1 iCloud sync, 2026-08-28): the kvstore
# entitlement is a restricted entitlement — it needs a real identity and an
# embedded provisioning profile; an ad-hoc signature gets the app killed at
# launch. The profile is created via the ASC API ("SpaceSyntaxApp Developer
# ID", MAC_APP_DIRECT) and lives in the repo beside the entitlements.
IDENTITY="Developer ID Application: LEANDRO NICHOLAS POCO (34HB2Y7F9A)"
mkdir -p "$APP/Contents/Frameworks"
cp "$ROOT/$DYLIB" "$APP/Contents/Frameworks/"
PROFILE="$ROOT/app/macos/Runner/SpaceSyntaxApp_DeveloperID.provisionprofile"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"

# Ship gate: the signing cert must be one the embedded profile actually
# lists, or AMFI refuses the app at launch with "No matching profile found"
# (amfid -413) — silently as far as codesign, notarization and spctl are
# concerned, since none of them check this; only AMFI does, and only at
# launch. This is the exact failure a build-3 install hit on 2026-09-18: the
# profile named only the Air's cert, so this Mac's own Developer ID
# signature (issued by the same team, same app, same everything else) still
# would not run here. Regenerate with
# `tools/asc-api.py make-profile-macos "SpaceSyntaxApp Developer ID" <path>`
# if this fails.
SIGN_SHA1=$(security find-identity -v -p codesigning | grep "$IDENTITY" | awk '{print $2}')
[ -n "$SIGN_SHA1" ] || { echo "GATE FAILED: no '$IDENTITY' identity in the keychain"; exit 1; }
MATCH=$(python3 - "$PROFILE" "$SIGN_SHA1" <<'PYEOF'
import hashlib, plistlib, subprocess, sys
profile, sign_sha1 = sys.argv[1], sys.argv[2].upper()
xml = subprocess.run(["security", "cms", "-D", "-i", profile], capture_output=True, check=True).stdout
p = plistlib.loads(xml)
found = [hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates", [])]
print("yes" if sign_sha1 in found else "no")
PYEOF
)
[ "$MATCH" = "yes" ] || {
  echo "GATE FAILED: signing identity $SIGN_SHA1 is not in $PROFILE's DeveloperCertificates"
  echo "  regenerate: tools/asc-api.py make-profile-macos \"SpaceSyntaxApp Developer ID\" \"$PROFILE\""
  exit 1
}
echo "   gate: signing cert $SIGN_SHA1 is in the embedded profile"
# concrete entitlements: codesign does no variable substitution, so the
# xcconfig-style $(...) forms in Runner/*.entitlements cannot be used here
ENT=$(mktemp).plist
cat > "$ENT" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.application-identifier</key>
	<string>34HB2Y7F9A.dev.leandrop0x.foreground</string>
	<key>com.apple.developer.team-identifier</key>
	<string>34HB2Y7F9A</string>
	<key>com.apple.developer.ubiquity-kvstore-identifier</key>
	<string>34HB2Y7F9A.dev.leandrop0x.foreground</string>
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<!-- required for the save panel: without it a sandboxed app cannot write
	     to the folder the analyst chooses, so every export fails -->
	<key>com.apple.security.files.user-selected.read-write</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.personal-information.location</key>
	<true/>
</dict>
</plist>
PLIST
find "$APP/Contents/Frameworks" -name '*.dylib' -o -name '*.framework' -maxdepth 1 | while read -r fw; do
  codesign --force --options runtime --sign "$IDENTITY" "$fw"
done
codesign --force --options runtime --entitlements "$ENT" --sign "$IDENTITY" "$APP"
rm -f "$ENT"

echo "== verify"
codesign -dv "$APP" 2>&1 | grep -E '^Identifier|^Signature'
codesign --verify --strict --deep "$APP" && echo "   codesign --verify --strict: OK"
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
echo "   SpaceSyntaxApp.app build $V ready: app/$APP"
echo "   (a signature passing this gate has not been proven to LAUNCH — that"
echo "    needs an actual install + open + log show check; see HANDOFF §0a)"
