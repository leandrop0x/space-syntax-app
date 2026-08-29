#!/bin/zsh
# Create the Play upload key for SpaceSyntaxApp.
#
#   tools/make-android-key.sh
#
# BACK THIS UP. ~/keys/spacesyntaxapp-upload.jks and the password written
# beside it in app/android/key.properties are how Google recognises a build as
# genuinely yours. Both are outside git by design (app/android/.gitignore
# excludes key.properties, *.jks and *.keystore) and ~/keys is outside the
# Dropbox folder, so neither is synced or committed anywhere.
#
# With Play App Signing (on by default) Google holds the actual app signing
# key and this is only the UPLOAD key, so losing it is recoverable through
# Play support rather than fatal. Losing it is still a bad day.
set -e
cd "$(dirname "$0")/.."

KEYS=~/keys
STORE=$KEYS/spacesyntaxapp-upload.jks
PROPS=app/android/key.properties
JAVA_HOME=${JAVA_HOME:-$(ls -d ~/dev/jdk-17*/Contents/Home 2>/dev/null | head -1)}
KEYTOOL=$JAVA_HOME/bin/keytool

[ -f "$STORE" ] && { echo "$STORE already exists — refusing to overwrite it"; exit 1; }
mkdir -p "$KEYS"
PW=$(openssl rand -base64 24)

"$KEYTOOL" -genkeypair -v \
  -keystore "$STORE" -alias upload \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -storepass "$PW" -keypass "$PW" \
  -dname "CN=Leandro Nicholas R. Poco, O=Consilio Operazioni Inc., L=Metro Manila, C=PH" \
  >/dev/null

umask 077
cat > "$PROPS" <<EOF
storePassword=$PW
keyPassword=$PW
keyAlias=upload
storeFile=$STORE
EOF
chmod 600 "$PROPS" "$STORE"

echo "upload key created:"
echo "  keystore  $STORE"
echo "  password  $PROPS  (gitignored, chmod 600)"
"$KEYTOOL" -list -v -keystore "$STORE" -storepass "$PW" 2>/dev/null \
  | grep -E 'Alias name|Valid from|SHA-256' | head -3
echo
echo "BACK UP BOTH FILES somewhere that is not this laptop."
