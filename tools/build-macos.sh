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
set -eo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

echo "== engine tests, both architectures (native + x86_64 under Rosetta)"
# The two slices are equal in RESULTS, not in BITS — segments.dxf coordinates
# differ in the 16th decimal digit between arm64 and x86_64 (the chip
# families' own floating-point maths, found by the Architect-Auditor seat via
# tools/oracle-run.sh-style comparison; see HANDOFF §0a). Both must still pass
# every test on their own terms.
cd core
~/.cargo/bin/cargo test --release -p ss-core -p ss-ffi 2>&1 | grep -E "^test |test result:"
~/.cargo/bin/cargo test --release --target x86_64-apple-darwin -p ss-core -p ss-ffi 2>&1 | grep -E "^test |test result:"
cd "$ROOT"

echo "== engine (universal dylib: arm64 + x86_64)"
# Build 38's dylib was arm64-only — the app executable and Flutter framework
# are universal (Xcode makes those without being asked), so the mismatch was
# silent past launch: the app opened fine on an Intel Mac and only failed at
# the first engine call. Build both slices explicitly and glue them with
# lipo; the gate below refuses to ship anything that isn't actually both.
#
# The plain (untargeted) build is ALSO kept, deliberately: `flutter test`'s
# FFI bridge test loads core/target/release/libss_ffi.dylib directly
# (engine.dart's own search path), not the --target-qualified directories —
# removing it would leave that test unable to find the engine at all.
cd core
~/.cargo/bin/cargo build --release -p ss-ffi
~/.cargo/bin/cargo build --release -p ss-ffi --target aarch64-apple-darwin
~/.cargo/bin/cargo build --release -p ss-ffi --target x86_64-apple-darwin
cd "$ROOT"
DYLIB=core/target/libss_ffi.dylib
mkdir -p core/target
lipo -create \
  core/target/aarch64-apple-darwin/release/libss_ffi.dylib \
  core/target/x86_64-apple-darwin/release/libss_ffi.dylib \
  -output "$DYLIB"

# ship gate, part 1: both architectures actually present in the glued dylib
ARCHS=$(lipo -archs "$DYLIB")
echo "   archs: $ARCHS"
echo "$ARCHS" | grep -q arm64   || { echo "GATE FAILED: no arm64 slice in $DYLIB"; exit 1; }
echo "$ARCHS" | grep -q x86_64  || { echo "GATE FAILED: no x86_64 slice in $DYLIB — not actually universal"; exit 1; }

# ship gate, part 2: same nine entry points as iOS, checked per architecture —
# a symbol present in one slice and not the other would ship a dylib that
# passes `nm` on this Mac's own arch and still fails on the other's.
for arch in arm64 x86_64; do
  SLICE=$(mktemp)
  lipo -thin "$arch" "$DYLIB" -output "$SLICE"
  GATE=$(nm -gU "$SLICE" | grep -cE "_ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)")
  rm -f "$SLICE"
  [ "$GATE" = "9" ] || { echo "GATE FAILED: $GATE/9 engine symbols in the $arch slice"; exit 1; }
  echo "   gate ($arch): $GATE/9"
done

echo "== app"
OAUTH_DEFINES=()
if [ -z "$DRIVE_DESKTOP_CLIENT_SECRET" ] && [ -f "$HOME/keys/spacesyntaxapp/drive-oauth.env" ]; then
  # shellcheck disable=SC1091
  source "$HOME/keys/spacesyntaxapp/drive-oauth.env"
fi
if [ -n "$DRIVE_DESKTOP_CLIENT_SECRET" ]; then
  OAUTH_DEFINES+=("--dart-define=DRIVE_DESKTOP_CLIENT_SECRET=$DRIVE_DESKTOP_CLIENT_SECRET")
fi
cd app && ~/dev/flutter/bin/flutter build macos --release "${OAUTH_DEFINES[@]}"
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
	<key>com.apple.security.device.camera</key>
	<true/>
	<key>com.apple.security.files.user-selected.read-write</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.network.server</key>
	<true/>
	<key>com.apple.security.personal-information.location</key>
	<true/>
</dict>
</plist>
PLIST
find "$APP/Contents/Frameworks" -maxdepth 1 \( -name '*.dylib' -o -name '*.framework' \) | while read -r fw; do
  codesign --force --options runtime --sign "$IDENTITY" "$fw"
done
codesign --force --options runtime --entitlements "$ENT" --sign "$IDENTITY" "$APP"
rm -f "$ENT"

echo "== verify"
codesign -dv "$APP" 2>&1 | grep -E '^Identifier|^Signature'
codesign --verify --strict --deep "$APP" && echo "   codesign --verify --strict: OK"
# Entitlements gate (build 45: this heredoc once lacked the camera and
# network.server keys that app/macos/Runner/Release.entitlements had, and
# nothing noticed). The SIGNED app's keys must equal Release.entitlements'
# keys - ignoring keys whose value uses $(...), which codesign cannot expand -
# plus exactly the three signing-only identity keys this script adds above.
python3 -I - "$APP" "$ROOT/app/macos/Runner/Release.entitlements" <<'PYEOF' || { echo "GATE FAILED: signed entitlements differ from Release.entitlements"; exit 1; }
import plistlib, subprocess, sys
app, src = sys.argv[1], sys.argv[2]
signed = plistlib.loads(subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", app],
                                       capture_output=True, check=True).stdout)
want = {k: v for k, v in plistlib.load(open(src, "rb")).items()
        if not (isinstance(v, str) and "$(" in v)}
signing_only = {"com.apple.application-identifier", "com.apple.developer.team-identifier",
                "com.apple.developer.ubiquity-kvstore-identifier"}
have = {k: v for k, v in signed.items() if k not in signing_only}
if have != want:
    print("  only in Release.entitlements:", sorted(set(want) - set(have)))
    print("  only in the signed app      :", sorted(set(have) - set(want)))
    print("  differing values            :", sorted(k for k in set(have) & set(want) if have[k] != want[k]))
    sys.exit(1)
print("   gate: signed entitlements match Release.entitlements (%d keys + %d signing-only)" % (len(want), len(signing_only & set(signed))))
PYEOF
# The embedded copy, not just the intermediate build/ file — signing has no
# reason to drop a slice, but this is the one that actually ships.
EMBEDDED_ARCHS=$(lipo -archs "$APP/Contents/Frameworks/libss_ffi.dylib")
echo "   embedded engine archs: $EMBEDDED_ARCHS"
echo "$EMBEDDED_ARCHS" | grep -q arm64 && echo "$EMBEDDED_ARCHS" | grep -q x86_64 \
  || { echo "GATE FAILED: the embedded dylib is not universal ($EMBEDDED_ARCHS)"; exit 1; }
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
echo "   SpaceSyntaxApp.app build $V ready, universal (arm64 + x86_64): app/$APP"
echo "   (a signature passing this gate has not been proven to LAUNCH — that"
echo "    needs an actual install + open + log show check; see HANDOFF §0a)"
