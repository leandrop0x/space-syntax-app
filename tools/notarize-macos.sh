#!/bin/zsh
# Build, sign, notarize and package the macOS app for public "install
# anywhere" distribution — no Gatekeeper warning on a machine that has
# never seen this app before.
#
#   tools/notarize-macos.sh
#
# This is tools/build-macos.sh's Developer ID signature (that script's own
# profile-membership gate already guards against the amfid -413 failure —
# see its comments and HANDOFF's 2026-09-18 "Developer ID signing FIXED"
# entry) carried one step further: notarized, stapled, and packaged into a
# DMG that is ITSELF notarized and stapled too. A downloaded DMG carries its
# own quarantine flag, checked separately from the app inside it, so both
# need the ticket — stapling only the app leaves the disk image itself
# flagged until it is opened once online.
#
# Output: app/build/macos/SpaceSyntaxApp-<build>.dmg
#
# Requires (same ASC API key already used by tools/upload-ios.sh):
#   ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8
#   ~/.appstoreconnect/private_keys/upload.json   {key_id, issuer_id}
# and the Developer ID Application identity already in this Mac's keychain
# with its serial in app/macos/Runner/SpaceSyntaxApp_DeveloperID.provisionprofile
# (build-macos.sh refuses before this script starts if it is not).
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
IDENTITY="Developer ID Application: LEANDRO NICHOLAS POCO (34HB2Y7F9A)"

echo "=== 1/6  build + sign (tools/build-macos.sh) ==="
./tools/build-macos.sh

APP="$ROOT/app/build/macos/Build/Products/Release/SpaceSyntaxApp.app"
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
echo "   notarizing build $V"

KEY=$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.appstoreconnect/private_keys/upload.json')))['key_id'])")
ISSUER=$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.appstoreconnect/private_keys/upload.json')))['issuer_id'])")
KEYFILE=$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_"$KEY".p8)

echo
echo "=== 2/6  notarize the app ==="
ZIPDIR=$(mktemp -d)
ditto -c -k --keepParent "$APP" "$ZIPDIR/SpaceSyntaxApp.zip"
xcrun notarytool submit "$ZIPDIR/SpaceSyntaxApp.zip" \
  --key "$KEYFILE" --key-id "$KEY" --issuer "$ISSUER" --wait
rm -rf "$ZIPDIR"

echo
echo "=== 3/6  staple + verify the app ==="
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vv "$APP"

echo
echo "=== 4/6  build the DMG ==="
DMG="$ROOT/app/build/macos/SpaceSyntaxApp-$V.dmg"
# Refuse to overwrite — a DMG at this path may already be the one a reviewer
# validated, or the one actually published. Silently replacing it destroyed
# exactly that once (2026-09-18: the Architect-Auditor seat could no longer
# re-verify the first mac-38 asset once this script's own `rm -f` had already
# taken it, before the owner had approved the swap). This build number's
# work is done; move the file aside yourself (keep it — do not delete it) if
# a genuine replacement is actually wanted, or bump pubspec.yaml for a new
# build number instead.
[ -f "$DMG" ] && { echo "GATE FAILED: $DMG already exists — refusing to overwrite it"; exit 1; }
DMGROOT=$(mktemp -d)
mkdir -p "$DMGROOT/SpaceSyntaxApp"
ditto "$APP" "$DMGROOT/SpaceSyntaxApp/SpaceSyntaxApp.app"
ln -s /Applications "$DMGROOT/SpaceSyntaxApp/Applications"
hdiutil create -volname "SpaceSyntaxApp" -srcfolder "$DMGROOT/SpaceSyntaxApp" -ov -format UDZO "$DMG"
rm -rf "$DMGROOT"
codesign --force --sign "$IDENTITY" "$DMG"

echo
echo "=== 5/6  notarize + staple the DMG ==="
xcrun notarytool submit "$DMG" \
  --key "$KEYFILE" --key-id "$KEY" --issuer "$ISSUER" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"

echo
echo "=== 6/6  done ==="
echo "   build $V ready: $DMG"
shasum -a 256 "$DMG"
echo
echo "   NOT installed, NOT published — that is a separate, owner-approved step."
