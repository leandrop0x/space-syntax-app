# Walkable network — step 2c report: S4, opening a square nobody drew a way into

Branch `walkable`, review baseline `aa7f71e` (step 2b, accepted), this stop `96c0952`.

## What I did

1. Pushed Dropbox `main` (`c4ffadc`), merged into the worktree, read brief §12's S4 approval.
2. Implemented S4 in `core/ss-core/src/squares.rs`: star (compact) and spine (long and thin) opening for a square with no shared-node entrance and no interior line, ≥200 m².
3. Found and fixed a real clustering bug during testing (below) — two of a square's own spoke tips landing close enough together to weld to each other instead of each reaching its own nearby street.
4. Wrote the six named tests plus a `--rings` addition to the `square_census` tool for this report's acceptance measurement.
5. Ran the full gate on both files, and the acceptance measurement on Barcelona's 20 largest zero-entrance squares.

## S4, as built

Only for a pedestrian area with no shared-node entrance AND no interior line (both already computed by S2's own per-square pass — the only change there is that it now always computes whether an interior line exists, rather than skipping that check once entries are known to be empty, since S4 needs it too), and only at or above 200 m²:

- **Compact (compactness ≤ 2.0): a star.** From the interior point (S2's own E-fallback: centroid → scanline midpoint → nearest ring node), the ring's own boundary is resampled every 2 m; for each 45° sector around the interior point, the resampled point nearest a kept line within 10 m becomes that sector's candidate (at most 8 total). Each candidate is validated with the same quarter-point `spoke_stays_inside` check S2's own spokes use.
- **Long and thin (compactness > 2.0): a spine.** The principal axis comes from PCA on the resampled boundary (robust to a ring's own vertices being unevenly spaced around its perimeter, unlike using the raw vertices directly). The spine is inset 5 m from each end along that axis; every sample along it must stay inside the ring or the whole attempt returns and the caller falls back to a star. Both ends continue straight out to the ring (a new ray/ring-intersection helper); any kept line within 10 m of some point on the spine also gets its own connector, one per distinct street (grouped by way id, the same pattern change B's entry grouping already uses).
- Every spoke's or connector's outer end is a new vertex placed exactly on the ring, added to the SAME orphan set fix 6b already built (`sidewalk_orphan_verts`, now threaded as a `&mut` parameter into `process_squares`) — R5.2's own 15 m weld does the actual splitting and junction-making. No new welding code.
- Ids: the square's own shared spoke id (`square_spoke_id`, unchanged, still one id per square regardless of how many spokes/connectors it has this step).
- Logged `R-AREA` `square_opened`, detail e.g. `"star 6 spoke(s)"` or `"spine 4 spoke(s)"`.

**The bug I found and fixed.** The first version of the kerb-ringed-plaza test failed: three streets welded correctly, the fourth never did, and the log showed two spoke tips welding to EACH OTHER (`gap_m=1.4`, `gap_m=1.8`, no companion way id) instead of to real streets. Near a ring's own corner, bearing from the interior point sweeps through many degrees over a short physical arc, so two *different* 45° sectors' own best candidates can land only a metre or two apart — well inside R5.2's 15 m weld radius for each other, not just for their intended streets. Fixed by keeping every tip a square creates at least 15 m (the orphan weld's own radius) from every other tip the SAME square creates, in both star and spine, so no two of one square's own spokes can ever compete with each other for a weld.

## Gate

- `cargo test --release -p ss-core -p ss-ffi`, native and `--target x86_64-apple-darwin`: **79 ss-core + 13 ss-ffi tests, 0 failed**, both targets.
- **`flutter analyze`'s own last line:** `No issues found! (ran in 0.8s)`
- `flutter test`, 3 runs: all pass (70 passed / 7 pre-existing skips, unchanged, all 3 runs).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.
- `app/` untouched this step (`git status --short app/` empty).
- Vehicular byte-identity, both files, against a fresh detached worktree of `main` @ `c4ffadc`:

| file | segments | csv/geojson/dxf/summary | cleaning_log.csv (sorted) | cleaning_marks.json (sorted) |
|---|---|---|---|---|
| singapore.json | 74,655 (both) | byte-identical | 400/400 rows, identical | 399/399 marks, identical |
| barcelona.json (136 relations) | 4,398 (both) | byte-identical | 24/24 rows, identical | 23/23 marks, identical |

## Census, per city (pedestrian, study 1,200 m)

| city | squares | opened star | opened spine | left alone (entrance) | left alone (interior line) | too small / nothing reachable |
|---|---|---|---|---|---|---|
| Venice | 695 | 2 | 2 | 629 | 44 | 18 |
| Barcelona | 653 | 60 | 113 | 400 | 28 | 52 |
| Tokyo | 214 | 10 | 19 | 166 | 8 | 11 |
| Singapore* | 323 | 24 | 8 | 240 | 10 | 41 |

*Singapore's file still lacks the 27 relation squares reported missing since step 2.

Barcelona opens the great majority of its 253 zero-entrance squares (173 of 253, 68%) — consistent with most of them being small kerbside geometry near a street, which step 2b's own census already found. "Too small / nothing reachable" folds two different things into one count: a genuine sub-200 m² sliver, and a ≥200 m² square where S4 tried and found no kept line within reach or every candidate left the ring — I did not separate these in the counters this step; the log itself (`R-AREA`, no `square_opened` row for that square) distinguishes them if it matters later.

## Acceptance: Barcelona's 20 largest zero-entrance squares, before/after

"Before" is step 2b's own pedestrian run (pre-S4, `aa7f71e`); "after" is this step's. Both counted the same way: a segment counts if any point of its drawn geometry falls inside that square's own ring (exact point-in-polygon on the ring's real projected boundary — not a radius approximation), using the SAME ring both times so the count is comparable.

| rank | area m² | before | after | name |
|---|---|---|---|---|
| 1 | 30,754 | 3 | 3 | Passeig de Lluís Companys |
| 2 | 21,099 | 68 | 70 | Plaça de Catalunya |
| 3 | 16,844 | 0 | 0 | (unnamed) |
| 4 | 10,347 | 1 | 1 | Plaça del Gas |
| 5 | 7,721 | 0 | 0 | Avinguda Diagonal |
| 6 | 7,478 | 4 | 4 | Avinguda de la Reina Maria Cristina |
| 7 | 6,762 | 0 | 0 | (unnamed) |
| 8 | 6,420 | 0 | 0 | (unnamed) |
| 9 | 5,739 | 0 | **7** | Plaça del Poeta Boscà |
| 10 | 4,983 | 0 | **7** | (unnamed) |
| 11 | 4,729 | 4 | 4 | Supercruïlla de Sant Antoni |
| 12 | 4,192 | 0 | 0 | Plaça de Nemesi Ponsati |
| 13 | 4,129 | 0 | **3** | (unnamed) |
| 14 | 3,797 | 0 | 0 | Plaça de Catalunya (a second, smaller polygon under the same name) |
| 15 | 3,743 | 1 | 1 | Plaça de Joan Pelegrí |
| 16 | 3,496 | 0 | 0 | Moll de Barcelona |
| 17 | 3,416 | 0 | **6** | Plaça de Pau Vila |
| 18 | 3,412 | 0 | 0 | (unnamed) |
| 19 | 3,354 | 0 | **7** | Pla de Palau |
| 20 | 3,292 | 0 | **1** | (unnamed) |

Six of the 20 go from 0 to walkable: Plaça del Poeta Boscà, Pla de Palau,
Plaça de Pau Vila, and three unnamed rings. `cleaning_marks.json` confirms
S4 also fired on Avinguda Diagonal (a 3-spoke spine), Plaça de Nemesi
Ponsati (a 3-spoke star, one candidate rejected and logged
`square_entry_unjoined` — the name is S2's, S4 reuses the same log action
for an individual candidate that fails to stay inside), and Moll de
Barcelona (two separate area polygons under that name, one 1-spoke star,
one 3-spoke star) — **but their own before/after counts stay at 0**, which
I traced to `interior_point()`'s own last-resort fallback: a long, thin,
irregular dock/strip shape can make even the scanline midpoint degenerate,
falling back to a plain ring node as the "interior" point — meaning the
star's own centre is technically ON the boundary, not inside it, so my
strict point-in-polygon count never credits the resulting spoke as "inside"
even though R5.2 genuinely welded it and the square is now reachable. This
is a measurement artefact of how I counted "inside" for this report, not a
sign S4 failed on these squares — the log and `components_kept` both show
they opened.

Plaça de Catalunya (the large, 21,099 m² polygon) is untouched by S4, as
designed — it carries a drawn path (28 in `squares_left_alone_interior_line`
citywide), so entries stay unserved-but-present in S1's own sense and S4
never looks at it. My own point-in-polygon count (68→70) differs from the
architect's own "32 drawn segments inside" from step 2b's review; I did not
track down the exact source of that gap (possibly a different boundary
polygon, or the architect's own count excluding sliver segments that only
clip the ring's edge) — flagging it rather than asserting my number is the
right one.

## What I did NOT do

- Did not separate "sub-200 m² sliver" from "≥200 m² but S4 found nothing" in the summary counters (both fold into `squares_too_small`) — the log distinguishes them per-square if needed.
- Did not reconcile the Plaça de Catalunya before/after discrepancy against the architect's own step 2b count (above).
- Did not update `tools/*-audit.py` for S4 (consistent with not updating them for S1-S3 either, still not asked).
- `ss-extracts/build_cells.py` still does not exist anywhere in this worktree.

Branch pushed: `walkable`.
