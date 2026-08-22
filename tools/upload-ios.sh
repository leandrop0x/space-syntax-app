#!/bin/zsh
# Export the current archive and upload it to TestFlight.
#
# No Apple ID login, no 2FA, no Xcode Organizer. Requires (one-time, already done):
#   ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8   App Store Connect API key
#   ~/.appstoreconnect/private_keys/upload.json          {key_id, issuer_id}
#   ~/.appstoreconnect/signing/dist.key + dist.cer       Apple Distribution identity
#   login keychain holds "Apple Distribution: ..."       imported from the above
#   ~/Library/MobileDevice/Provisioning Profiles/        App Store profile naming that cert
set -e
cd "$(dirname "$0")/.."
KEY=$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.appstoreconnect/private_keys/upload.json')))['key_id'])")
ISSUER=$(python3 -c "import json,os;print(json.load(open(os.path.expanduser('~/.appstoreconnect/private_keys/upload.json')))['issuer_id'])")
cd app

WANT=$(grep '^version:' pubspec.yaml | sed 's/.*+//')
rm -rf build/ios/ipa   # a stale IPA must never survive a failed export
xcodebuild -exportArchive \
  -archivePath build/ios/archive/Runner.xcarchive \
  -exportOptionsPlist ios/ExportOptions.plist \
  -exportPath build/ios/ipa

IPA=$(ls -t build/ios/ipa/*.ipa | head -1)
TMP=$(mktemp -d); unzip -o -q "$IPA" -d "$TMP"
GOT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$TMP"/Payload/*.app/Info.plist)
SYMS=$(nm -gU "$TMP"/Payload/*.app/Runner 2>/dev/null | grep -o '_ss_[a-z_]*' | sort -u | grep -c .)
rm -rf "$TMP"

echo "version: want $WANT, ipa $GOT   FFI symbols: $SYMS"
[ "$WANT" = "$GOT" ] || { echo "FAIL: IPA is not this build"; exit 1; }
[ "$SYMS" = "9" ]    || { echo "FAIL: ship gate $SYMS/9"; exit 1; }

xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$KEY" --apiIssuer "$ISSUER"
