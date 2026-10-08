#!/bin/zsh
# Create the Play upload key for SpaceSyntaxApp.
#
#   tools/make-android-key.sh            # refuses if a key already exists
#   tools/make-android-key.sh --rotate   # retires the old key first, silently
#
# BACK THIS UP. ~/keys/spacesyntaxapp-upload.jks and the password written
# beside it in ~/keys/spacesyntaxapp/key.properties are how Google recognises
# a build as genuinely yours. Both live under ~/keys, entirely outside the
# repo (and so outside git and outside Dropbox, whether the repo is on a
# machine that syncs the project folder or not) — a key.properties INSIDE the
# repo, even gitignored, still syncs to every machine on the Dropbox account,
# which is exactly what happened until 2026-09-18.
#
# With Play App Signing (on by default) Google holds the actual app signing
# key and this is only the UPLOAD key, so losing it is recoverable through
# Play support rather than fatal. Losing it is still a bad day.
set -e
cd "$(dirname "$0")/.."

KEYS=~/keys
STORE=$KEYS/spacesyntaxapp-upload.jks
PROPS=$KEYS/spacesyntaxapp/key.properties
JAVA_HOME=${JAVA_HOME:-$(ls -d ~/dev/jdk-17*/Contents/Home 2>/dev/null | head -1)}
KEYTOOL=$JAVA_HOME/bin/keytool

if [ -f "$STORE" ] && [ "$1" != "--rotate" ]; then
  echo "$STORE already exists — refusing to overwrite it. Use --rotate to retire it first."
  exit 1
fi

# The owner types the password; this script never invents, prints or stores it
# anywhere but the chmod-600 key.properties Gradle needs. It is passed to
# keytool through the environment (not the command line, so `ps` cannot see it).
[ -t 0 ] || { echo "run this in a Terminal window: it asks you to type the new password"; exit 1; }
echo "Type the new upload-key password (6+ characters; nothing shows as you type)."
read -rs "PW?New password: "; echo
read -rs "PW2?Again: "; echo
[ "$PW" = "$PW2" ] || { echo "the two did not match; nothing created, nothing retired"; exit 1; }
[ ${#PW} -ge 6 ] || { echo "too short for keytool; nothing created, nothing retired"; exit 1; }
export SSA_KEY_PW="$PW"

# (Asked for BEFORE the old key is retired, so a mistyped pair changes nothing.)

if [ -f "$STORE" ]; then
  if [ "$1" = "--rotate" ]; then
    # Move the old key + its password file aside, whole, never opening
    # either — this script has no business reading a password it is about
    # to retire, only moving the files that hold it.
    RETIRED="$KEYS/retired-$(date +%Y%m%d)"
    [ -e "$RETIRED" ] && RETIRED="$RETIRED-$(date +%H%M%S)"   # never merge into or overwrite an earlier retirement
    mkdir -p "$RETIRED"
    chmod 700 "$RETIRED"
    mv "$STORE" "$RETIRED/"
    [ -f "$PROPS" ] && mv "$PROPS" "$RETIRED/"
    echo "retired the old key to $RETIRED (contents not read, not shown)"
  else
    echo "$STORE already exists — refusing to overwrite it. Use --rotate to retire it first."
    exit 1
  fi
fi
mkdir -p "$(dirname "$PROPS")"

"$KEYTOOL" -genkeypair -v \
  -keystore "$STORE" -alias upload \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -storepass:env SSA_KEY_PW -keypass:env SSA_KEY_PW \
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
echo "  password  $PROPS  (outside the repo entirely, chmod 600)"
"$KEYTOOL" -list -v -keystore "$STORE" -storepass:env SSA_KEY_PW 2>/dev/null \
  | grep -E 'Alias name|Valid from|SHA-256' | head -3
echo
echo "BACK UP BOTH FILES somewhere that is not this laptop."
