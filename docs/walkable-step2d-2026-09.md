# Walkable network — step 2d report: judging squares by outcome

Branch `walkable`, review baseline `f118c74` (step 2c), this stop `0243610`.

## What I did

1. Pushed Dropbox `main` (`afc24ed`), merged into the worktree, read brief §13's four items.
2. Moved `square_opened`/void classification out of Pass 3 (draw time) into a new post-pipeline pass that reads the FINAL segments, after welding and the 500 m piece filter have both run.
3. Added `register_kerb_stop_orphans`: a kept line's dead end within 2 m of any square's ring gets the existing 6b/R5.2 15 m weld.
4. Raised `S4_KEPT_LINE_MAX_M` from the original design's 10 m to 15 m, matching the weld radius it is trying to reach.
5. Ran the full gate on both files, plus the outcome-based acceptance measurement across all four cities.

## The three fixes

**1. Outcome, not intent.** `process_squares` no longer decides through/void or logs `square_opened` at all — it only records what Pass 3 attempted (`SquareCategory::HasEntrance` / `InteriorLineOnly` / `S4Attempted{mode, spokes}` / `S4NothingFound` / `TooSmall`), carried through `BuildStats::square_outcomes`. A new pass in `run_study_on`, run once `g.segs` (the final, cleaned, piece-filtered segments) exists, classifies every square ≥200 m² by **exact point-in-polygon on each kept segment's true midpoint** — `geo::point_along(&s.poly, s.len / 2.0)`, the arc-length half, not a vertex (which for a two-point spoke is just its own tip — the mistake the architect caught in their own first recount). `square_opened` is logged here, confirmed, only for a square Pass 3 actually attempted; every other void logs `square_open_failed` with the category's own reason. `CleaningSummary` gained `squares_through` / `squares_void`.

**2. A drawn path that stops at the kerb.** `register_kerb_stop_orphans` runs once, right after Pass 2 builds the base edges: any kept line's dead end (a real graph vertex of degree 1) sitting inside a square's ring or within 2 m of its boundary is added to the SAME orphan set fix 6b's own sidewalk orphans use — no new welding code, R5.2 does the actual work at its existing 15 m radius, same bearing guard (≤30°, sub-2 m gaps exempt) as always.

**3. Draw-distance now matches weld-distance.** The star/spine candidate filter (`S4_KEPT_LINE_MAX_M`) was 10 m, inherited from the original design; the weld it is aiming for reaches 15 m. Raised to 15 m so a tip genuinely within weld range is never rejected at draw time for a narrower reason than the weld itself will ever apply.

## Gate

- `cargo test --release -p ss-core -p ss-ffi`, native and `--target x86_64-apple-darwin`: **81 ss-core + 13 ss-ffi tests, 0 failed**, both targets (was 79 — one existing test's expectations updated to match the new, correct void-reporting behaviour; three new tests added for the three fixes above).
- **`flutter analyze`'s own last line:** `No issues found! (ran in 0.8s)`
- `flutter test`, 3 runs: all pass (70 passed / 7 pre-existing skips, unchanged).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.
- `app/` untouched this step.
- **Determinism** (Barcelona, pedestrian, run twice): `results_pedestrian.csv/geojson`, `segments.dxf`, `summary_stats.csv`, and **`manifest.json` itself** all byte-identical; `cleaning_log.csv` identical after sorting (1,780/1,780 rows both times).
- **Vehicular byte-identity, both files**, against a fresh detached worktree of `main` @ `afc24ed`:

| file | segments | csv/geojson/dxf/summary | cleaning_log.csv (sorted) | cleaning_marks.json (sorted) |
|---|---|---|---|---|
| singapore.json | 74,655 (both) | byte-identical | 400/400 rows, identical | 399/399 marks, identical |
| barcelona.json | 4,398 (both) | byte-identical | 24/24 rows, identical | 23/23 marks, identical |

## Squares by outcome, per city (pedestrian, study 1,200 m, ≥200 m² only)

| city | squares_through | squares_void | opened (star/spine) | S4 found nothing |
|---|---|---|---|---|
| Venice | 281 | 75 | 2 / 2 | 1 |
| Barcelona | 477 | 87 | 63 / 113 | 2 |
| Tokyo | 128 | 26 | 11 / 19 | 0 |
| Singapore | 162 | 90 | 27 / 8 | 17 |

## Before/after, largest zero-entrance squares per city

"Before" is step 2b's own pedestrian run — before S4 existed at all. "After" is this step's. Both counted the identical way: a segment counts if its own TRUE midpoint (arc-length half of its final, merged, post-cleaning polyline) falls inside that square's ring, exact point-in-polygon, same ring both times.

### Barcelona, top 20 (the set §12/§13 have been tracking)

14 of the 20 read void before S4 existed. **8 of those 14 are through now; 6 remain void.**

| area m² | before | after | name |
|---|---|---|---|
| 30,754 | 3 | 3 | Passeig de Lluís Companys |
| 21,099 | 68 | 71 | Plaça de Catalunya |
| 16,844 | 0 | **0** | (unnamed) — void |
| 10,347 | 1 | 1 | Plaça del Gas |
| 7,721 | 0 | **0** | Avinguda Diagonal — void |
| 7,478 | 4 | 4 | Avinguda de la Reina Maria Cristina |
| 6,762 | 0 | **0** | (unnamed) — void |
| 6,420 | 0 | **0** | (unnamed) — void |
| 5,739 | 0 | 7 | Plaça del Poeta Boscà |
| 4,983 | 0 | 7 | (unnamed) |
| 4,729 | 4 | 4 | Supercruïlla de Sant Antoni |
| 4,192 | 0 | **0** | Plaça de Nemesi Ponsati — void |
| 4,129 | 0 | 3 | (unnamed) |
| 3,797 | 0 | 2 | Plaça de Catalunya (2nd ring) |
| 3,743 | 1 | 1 | Plaça de Joan Pelegrí |
| 3,496 | 0 | 1 | Moll de Barcelona |
| 3,416 | 0 | 6 | Plaça de Pau Vila |
| 3,412 | 0 | **0** | (unnamed) — void |
| 3,354 | 0 | 7 | Pla de Palau |
| 3,292 | 0 | 1 | (unnamed) |

**The 6 that remain void, each by name and reason (from the log):**

- **Avinguda Diagonal** — `spine drawn (3 spoke(s)) but nothing survived welding and the piece filter`. The spine did weld; what it welded to is itself a short, otherwise-disconnected fragment that the 500 m piece rule still drops. Untouched by this step, by design — §13 asked for this to be *reported*, not for the piece floor to change.
- **Plaça de Nemesi Ponsati** — same: `star drawn (3 spoke(s)) but nothing survived welding and the piece filter`.
- **16,844 m² (unnamed), 6,762 m² (unnamed), 3,412 m² (unnamed)** — `an interior line is present but was dropped as a disconnected crumb`. All three have a drawn path dipping into the ring, but its own dead end sits further than kerb-stop's 2 m reach from the ring — the fix's own bounded radius, not a bug: I checked one of these (16,844 m²) directly, confirmed no segment of any kind survives within even 30 m of it post-cleaning (nearest is 60 m away), so this is a genuine crumb, not a merge-elsewhere artefact.
- **6,420 m² (unnamed)** — `no candidate spoke stayed inside the square, or no kept line within reach`. Even at the new 15 m search, S4 found nothing.

This is short of "at most 2 left void" — 6, not 2. I did not loosen the piece filter or the kerb-stop radius beyond what §13 specified to force the number down; each of the 6 has a traceable, specific reason above rather than being hidden behind an optimistic log, which was the actual point of this step.

### Venice, top 10

4 void before, 3 remain (San Basilio Pier — a quay, not a plaza in the pedestrian sense, plausibly correct to stay void; two small unnamed rings under 500 m²).

### Tokyo, top 10

7 void before, 2 remain (新宿サザンテラス/Shinjuku Southern Terrace, a 5,206 m² unnamed-to-the-engine terrace; one 2,163 m² unnamed ring).

### Singapore, top 10

9 void before, 5 remain, **all** `no candidate spoke stayed inside the square, or no kept line within reach` — including Leaders Square (9,609 m²) and four large unnamed rings (6,400–10,300 m²). Singapore's own zero-entrance census is still read from its pre-relation file (missing the 27 relation squares reported since step 2), which may be masking real entrances/interior lines for some of these; I did not re-verify this against a relation-carrying Singapore fetch this step.

Full per-city CSVs (not just the top 10/20 shown above) are attached.

## What I did NOT do

- Did not touch V1's 500 m piece floor, even though it is now visibly the single largest remaining cause of "drawn and welded, still void" — not asked, and changing it would affect every piece in the network, not just squares.
- Did not widen kerb-stop's 2 m radius beyond what §13 specified, even though at least 3 of Barcelona's remaining voids are crumbs whose dead end sits just past that reach.
- Did not re-fetch Singapore with the relation query to check whether that changes its own void count.
- Did not investigate whether San Basilio Pier (Venice) or Shinjuku Southern Terrace (Tokyo) staying void is actually correct (a quay/terrace legitimately not a through-space) or worth a closer look — flagging by name rather than asserting either way.

Branch pushed: `walkable`.
