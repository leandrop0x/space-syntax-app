#!/bin/zsh
# Build an over-the-air patch (Dart code only) for a published Android release.
#
#   tools/patch-android.sh 1.0.0+45            # to the STAGING track
#   tools/patch-android.sh 1.0.0+45 stable     # promote path: only with the owner's yes
#   DRY_RUN=1 tools/patch-android.sh 1.0.0+45  # print the command, run nothing
#
# Round 45, step 3. A patch is a PUBLISH: it needs a change summary and the
# owner's yes, like any upload. Run it as `taskpolicy -b tools/patch-android.sh ...`.
#
# Refuses to run without the release version it patches. Shorebird compares the
# build against that release and refuses native differences (the Rust engine,
# permissions, plugins, assets); this script never passes --allow-native-diffs
# or --allow-asset-diffs, and never will.
set -e
cd "$(dirname "$0")/.."

REL=$1
TRACK=${2:-staging}
[ -n "$REL" ] || { echo "usage: tools/patch-android.sh <release-version, e.g. 1.0.0+45> [staging|stable]"; exit 1; }
[[ "$REL" =~ '^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$' ]] || { echo "release version must look like 1.0.0+45 (got: $REL)"; exit 1; }
[ "$REL" != "latest" ] || { echo "name the release; 'latest' is not accepted"; exit 1; }
[[ "$TRACK" = staging || "$TRACK" = stable ]] || { echo "track must be staging or stable"; exit 1; }

export GRADLE_OPTS="-Dorg.gradle.daemon=false ${GRADLE_OPTS}"
SHOREBIRD=${SHOREBIRD:-$HOME/.shorebird/bin/shorebird}

CMD=("$SHOREBIRD" patch android --release-version "$REL" --track "$TRACK")
if [ -n "$DRY_RUN" ]; then
  echo "DRY RUN - nothing is run"
  echo "   (in app/)  ${CMD[*]}"
  exit 0
fi
[ -x "$SHOREBIRD" ] || { echo "no Shorebird CLI at $SHOREBIRD"; exit 1; }
cd app
"${CMD[@]}"
