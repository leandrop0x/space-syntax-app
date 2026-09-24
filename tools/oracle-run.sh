#!/bin/zsh
# End-to-end oracle run: our engine and depthmapX on the SAME segment map.
#
#   tools/oracle-run.sh <extract.json> <lat> <lon> <study_m> [radius] [variant]
#
# variant: vehicular (the default, today's network) or pedestrian (the
# walkable network). It is passed to ss-cli as --variant, and the comparison
# reads the results file that variant writes. Walkable has no Rn: give it a
# finite radius.
#
# Requires depthmapXcli on PATH (v0.9.1 — the pinned oracle, methods spec §1).
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
EXTRACT=$1; LAT=$2; LON=$3; STUDY=$4; RADIUS=${5:-n}; VARIANT=${6:-vehicular}
case "$VARIANT" in
  vehicular|pedestrian) ;;
  *) echo "variant must be vehicular or pedestrian, got '$VARIANT'"; exit 1 ;;
esac
WORK=${ORACLE_WORK:-/tmp/oracle-run}
rm -rf "$WORK"; mkdir -p "$WORK"

DMX=$(command -v depthmapXcli || echo "$HOME/.local/bin/depthmapXcli")
[ -x "$DMX" ] || { echo "depthmapXcli not found"; exit 1; }
echo "oracle: $("$DMX" -v 2>&1 | head -1)   network: $VARIANT"

echo "=== 1/3  our engine ==="
# Ask the engine for exactly the radius under test. Without this it fell back to
# its default radius set and the rig looked for a column that was never computed.
# arrays, not strings: zsh does not word-split an unquoted parameter, so
# RADII="--radii 100" would arrive as ONE argv entry and be silently ignored
EXTRA=()
if [ "$RADIUS" = "n" ]; then EXTRA=(--rn); else EXTRA=(--radii "$RADIUS"); fi
# Both sides must see the SAME geometry. depthmapX receives chords, so the
# engine analyses chords too -- otherwise a real network compares polyline
# bearings against straight-line ones and every measure diverges.
STRAIGHT="--straight"
"$ROOT/core/target/release/ss-cli" run --extract "$EXTRACT" \
  --lat "$LAT" --lon "$LON" --study-m "$STUDY" "${EXTRA[@]}" $STRAIGHT \
  --variant "$VARIANT" --out "$WORK/ours" \
  | grep -E "network|dxf|NOTE"

echo "=== 2/3  depthmapX on the same segment map ==="
"$DMX" -m IMPORT     -f "$WORK/ours/segments.dxf" -o "$WORK/o.graph"  -it drawing   >/dev/null
"$DMX" -m MAPCONVERT -f "$WORK/o.graph"  -o "$WORK/os.graph" -co segment -con s     >/dev/null
"$DMX" -m SEGMENT    -f "$WORK/os.graph" -o "$WORK/or.graph" \
       -st tulip -stb 1024 -sic -sr "$RADIUS" -srt metric                            >/dev/null
"$DMX" -m EXPORT     -f "$WORK/or.graph" -o "$WORK/oracle.csv" -em shapegraph-map-csv >/dev/null
echo "  wrote $WORK/oracle.csv"

echo "=== 3/3  compare (methods spec 12.2) ==="
python3 "$ROOT/tools/oracle-rig.py" "$WORK/ours/results_${VARIANT}.csv" \
        "$WORK/oracle.csv" --radius "$RADIUS"
