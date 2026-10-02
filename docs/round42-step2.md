# Round 42 — step 2: report (P30, faster cleaning on whole regions)

**Branch `round42`.** Core only (plus a test and docs): `analyze.rs` 0 lines,
no app change. Every heavy command ran at background priority
(`taskpolicy -b`), so every time below is on the efficiency cores — slower than
round 41's ~12 minutes on the performance cores, but like for like: both
builds the same way, on the same map.

## Result against the aim (under 2 minutes on Paris)

**Met.** Paris region, walkable, 219,101 segments — everything before the
analysis:

| stage | main (before) | branch (after) |
|---|---|---|
| build: read + network | 8.7 s | 7.5 s |
| build: kerb-stop orphans | **99.7 s** | 0.07 s |
| build: squares (Pass 3) | **864.0 s** | 1.8 s |
| build: square census | **1,080.3 s** | 3.3 s |
| clean: remove_duplicates | 0.2 s | 0.1 s |
| clean: induce_junctions | **402.0 s** | 0.6 s |
| clean: heal_endpoints | 0.2 s | 0.2 s |
| clean: merge_degree2 | 0.1 s | 0.1 s |
| edits + finalize_topology, gates, segments | 0.3 s | 0.4 s |
| square outcomes (after segments) | **104.4 s** | 0.05 s |
| **total before the analysis** | **≈ 2,560 s (42.7 min)** | **≈ 14 s** |
| analysis (unchanged code) | 316 s | 177 s |
| whole run, wall clock | 2,897 s | ~200 s |

(The analysis is untouched; its time varies with what else the efficiency
cores are doing.)

**The 12 minutes were not where the brief thought.** `heal_endpoints` takes
0.2 s; `rebuild_adj` cost time only because `induce_junctions` called it after
every single weld. Most of the time was in the walkable network's square
handling — four places that compared every square with every dead end, every
edge, every other square or every segment.

**A vehicular region** (the same Paris map, vehicular — no squares):
induce_junctions 9.86 s → 0.22 s; the whole run 69.7 s → 56.4 s.

## What changed, and why (core/ only; analyze.rs untouched)
Profiling the Paris region walkable run (`sample` on the live process) showed
the ~12 minutes were NOT in `heal_endpoints`/`rebuild_adj` proper but in
O(n^2) loops in the walkable network build and in one cleaning rule:
1. `squares::register_kerb_stop_orphans` — every dead end tested against every
   square ring. Now a grid of ring boxes (padded 2 m + 1 m slack); same exact
   test on the candidates; yes/no answer unchanged.
2. `squares::process_squares` — `interior_line_vertices` and `kept_edges_near`
   scanned all edges per square; `count_shared_edges` tested all square pairs.
   Now an `EdgeGrid` (edges by box cell, synced as spokes are appended — edges
   are only ever appended there) returns candidates in ascending edge order;
   the original box test + exact test are applied to them, so selection and
   order are identical. Shared-edge pairs come from a ring-box grid (pad
   0.2 m + 1 m).
3. `squares::census` — same: `shares_an_edge` over nearby rings only, `dist`
   over nearby kept edges (a min, order-independent).
4. `lib.rs` square-outcome pass — every square x every segment midpoint; now
   midpoints indexed by cell, tested only inside the ring's box (a point
   outside the box cannot be inside the ring).
5. `clean::induce_junctions` called `net.rebuild_adj()` after EVERY weld; now
   `refresh_adj` rebuilds only the touched vertices' lists exactly as
   `rebuild_adj` would (alive incident edges, once, ascending edge order).
6. ss-ffi test race: `error_paths_are_json` cleared the process-wide SESSION
   without the PIPELINE guard, so it could empty the session in the middle of
   `a_finished_analysis_survives_until_its_results_are_written` (between its
   open_session and its chunk) — the Intel-slice failure under load. It now
   takes the guard. Nothing checked is weakened.
Also a unit test: indexed `count_shared_edges` == all-pairs on a packed field.

## Proof — byte-identical outputs, against a fresh `main` build

Reference: `ss-cli` built from `main`'s `core/` (unchanged since `1ef10ac`).
Branch: this commit's `ss-cli`. Compared: every output file (results CSV,
GeoJSON, DXF, summary, manifest, SVG map where written) byte for byte, and the
cleaning log sorted (its row order already varies between two runs of
`main`).

| case | main vs branch | branch run 1 vs run 2 |
|---|---|---|
| Singapore vehicular | IDENTICAL | IDENTICAL |
| Barcelona vehicular (136 relation squares) | IDENTICAL | IDENTICAL |
| Venice walkable | IDENTICAL | IDENTICAL |
| Barcelona walkable | IDENTICAL | IDENTICAL |
| **Paris region walkable** (219,101 segments, R400–R2000) | IDENTICAL | IDENTICAL |
| Paris region vehicular | IDENTICAL | — |

`vehicular_proof.sh` with `REF=` the fresh main build: Singapore and Barcelona
IDENTICAL, sorted logs d38f22b4fa / c5752db791 on both sides.
**One honest note:** the Paris region reference was `main` with the
measurement-only timing patch (it prints to stderr and nothing else); an
unpatched `main` Paris run (another 45 minutes) was not repeated. The four
small studies used the unpatched `main` build.

## The ss-ffi test that failed once under load

`a_finished_analysis_survives_until_its_results_are_written` opens the
process-wide engine session, then runs a chunk on it. Every test that touches
that session takes a shared lock (`PIPELINE`) — except
`error_paths_are_json`, which set the session to empty without it. Cargo runs
tests in parallel, so that test could empty the session between the other
test's `open_session` and its `chunk`; under load (the Intel slice under
Rosetta, the efficiency cores) the window is wide enough to hit. It now takes
the lock. What either test checks is unchanged. After the fix: the ss-ffi
suite on the Intel slice, at background priority, five times in a row: 13
passed each time. (The race is reasoned from the code; I could not force the
original failure on demand.)

## Gate
`cargo test --release`: 86 + 13 native, 86 + 13 on `x86_64-apple-darwin`
(86 includes the new `indexed_shared_edge_count_equals_all_pairs`).

## How to re-run
Maps: `python3 ~/dev/ssa-walkable-data/boundary-step4/assemble.py
~/dev/ssa-walkable-data/paris_region 48.75 2.15 49.0 2.45 48.86207 2.34639
paris_region.json`. Stage times: copy `main`'s and the branch's `core/` into
scratch folders, apply `python3 ~/dev/ssa-walkable-data/p30/timing_patch.py
<copy>/core` to each, `taskpolicy -b cargo build --release -p ss-cli`, then
`SS_STAGE_TIMES=1 taskpolicy -b /usr/bin/time -l <ss-cli> run --extract
paris_region.json --lat 48.875 --lon 2.3 --radii 400,800,1200,2000 --variant
pedestrian --region-box 48.75,2.15,49.0,2.45 --out <dir>` (and `--variant
vehicular`). The timing patch is NOT committed: it is a measuring tool only.
Proof: `REF=<main ss-cli> taskpolicy -b zsh tools/architect/vehicular_proof.sh
~/dev/ssa-round42`, plus the same runs compared file by file.
