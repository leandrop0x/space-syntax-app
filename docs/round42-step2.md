# Round 42 — step 2: WIP notes (P30, faster cleaning on whole regions)

**Work in progress — not a report.** Written so a fresh window can take over.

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

## Measured so far (Paris region walkable, 219,101 segments, both builds at
`taskpolicy -b`, same map; per-stage timer from `timing_patch.py`, stderr only)
Branch: build read+network 7.49 s, kerb-stop 0.07, squares (Pass 3) 1.81,
square census 3.27, clean (all rules) ~1.1, finalize 0.07, segments 0.33,
square outcomes 0.05 → **~14 s before analysis** (analysis 177 s on the
efficiency cores). Main ("before"): RUNNING at the time of writing
(`scratchpad/prof/main_run.log`); round 41 measured ~12 min on performance
cores.

## Proofs: done / remaining
Done: none yet on the final code (ss-core unit tests passed earlier: 85).
Remaining: vehicular_proof.sh (REF= fresh main), walkable Venice + Barcelona,
Paris region walkable — each run twice; manifest compared too; vehicular region
timing (Paris region vehicular) before/after; cargo test native + Intel; full
ss-ffi tests under load.

## Exact commands
Maps: `python3 ~/dev/ssa-walkable-data/boundary-step4/assemble.py
~/dev/ssa-walkable-data/paris_region 48.75 2.15 49.0 2.45 48.86207 2.34639
paris_region.json`. Timed builds: `git archive main core | tar x` into a
scratch dir; `python3 ~/dev/ssa-walkable-data/p30/timing_patch.py <tree>/core`
(applied identically to main and branch copies); `taskpolicy -b cargo build
--release -p ss-cli`. Run: `SS_STAGE_TIMES=1 taskpolicy -b /usr/bin/time -l
<ss-cli> run --extract paris_region.json --lat 48.875 --lon 2.3 --radii
400,800,1200,2000 --variant pedestrian --region-box 48.75,2.15,49.0,2.45 --out
<dir>`. Proof: `REF=<fresh main ss-cli> taskpolicy -b zsh
tools/architect/vehicular_proof.sh ~/dev/ssa-round42`.
