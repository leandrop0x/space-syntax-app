#!/bin/zsh
# Always at background priority (owner, 2 Oct): on Apple silicon this keeps the run on the efficiency
# cores, so it never competes with PlaceWright. Children inherit it.
[ -z "$SS_BG" ] && exec env SS_BG=1 taskpolicy -b zsh "$0" "$@"
# tools/architect/vehicular_proof.sh [TREE]   — the numbers-are-untouchable proof, run by the REVIEWER, not the coder.
# Builds nothing on main. REFERENCE: by default the aarch64-apple-darwin ss-cli in the Dropbox tree, which is the
# PRE-WALKABLE build of 18 Sep 2026 — the strictest vehicular reference there is (main's engine was proven identical to
# it at every walkable step). It is NOT current main: for a walkable comparison, set REF= to a fresh build of main's
# core (git archive main core | tar x; cargo build --release -p ss-cli). Compared against the branch's, on the two reference extracts, vehicular, study 1200, radii 400,800.
# PASS = results CSV, GeoJSON, DXF and summary byte-identical AND the SORTED cleaning logs identical (row order is
# nondeterministic even between two runs of main's own binary — HashMap iteration — so compare sorted).
T=${1:-$HOME/dev/ssa-walkable}; D=$HOME/dev/ssa-walkable-data; O=$(mktemp -d)
MAIN=${REF:-$(ls $HOME/Dropbox/LRP48GBMiniWorking/space-syntax-app/core/target/{aarch64-apple-darwin/,}release/ss-cli 2>/dev/null | head -1)}
echo "reference ss-cli: $MAIN ($(stat -f '%Sm' "$MAIN"))"
( cd $T/core && ~/.cargo/bin/cargo build --release -p ss-cli 2>&1 | tail -1 ); BR=$T/core/target/release/ss-cli
for c in "singapore 1.30504 103.8318" "barcelona 41.3825 2.1769"; do
  set -A P ${=c}
  $MAIN run --extract $D/$P[1].json --lat $P[2] --lon $P[3] --study-m 1200 --radii 400,800 --out $O/m_$P[1] >/dev/null 2>&1
  $BR   run --extract $D/$P[1].json --lat $P[2] --lon $P[3] --study-m 1200 --radii 400,800 --out $O/b_$P[1] >/dev/null 2>&1
  ok=1; for f in results_vehicular.csv results_vehicular.geojson segments.dxf summary_stats.csv; do cmp -s $O/m_$P[1]/$f $O/b_$P[1]/$f || ok=0; done
  echo "$P[1]: results/geojson/dxf/summary $([ $ok = 1 ] && echo IDENTICAL || echo DIFFER) | sorted cleaning_log reference $(sort $O/m_$P[1]/cleaning_log.csv | shasum | cut -c1-10) vs branch $(sort $O/b_$P[1]/cleaning_log.csv | shasum | cut -c1-10)"
done
echo "(barcelona.json carries 136 relation squares: it proves a vehicular study ignores them)"
