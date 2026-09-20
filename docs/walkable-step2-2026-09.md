# Walkable network — step 2b report: squares, four things sent back

Branch `walkable`, review baseline `dbc271d` (step 2), this stop `fd9bf33` (code) + report commit below.

## What I did

1. Pushed Dropbox `main` (`2cfb236`), merged into the worktree, read brief §11's four items.
2. Fixed the `flutter analyze` warning (`test/regions_test.dart:136`, an unused `Directory` binding) and verified the analyzer's own last line, pasted below and in every gate section from now on.
3. Gated relation assembly on `GraphVariant::Pedestrian` in both `Net::from_extract` and `Net::from_extract_file` — a vehicular build now never even collects `relations` off the wire, so a broken one can never surface as an `R-AREA` row in a car study's log. Added a regression test and re-ran the vehicular byte-identity proof on two files.
4. Rewrote relation chaining (`squares::chain_rings`) to emit one square per CLOSED outer ring instead of forcing every outer member into a single chain, with reversal handled per piece regardless of storage direction. Re-fetched nothing (Venice/Barcelona/Tokyo already carry relations from step 2) — just re-ran the pipeline.
5. Wrote the four skipped tests (determinism, the concave end-to-end case, the V1b interaction, F1g/6b non-interaction), added a `square_census` measurement (engine-side, read-only, never consulted by the pipeline) and a small `square_census` example binary to produce it, and characterised the zero-entrance and edge-sharing squares per city as asked. Committing this report into the repo, which step 2 did not do.

## 1. The gate claim was false

Fixed. `test/regions_test.dart:136` bound a `Directory` to `d` only for its
`createSync` side effect and never read `d` again — replaced the binding
with a bare statement.

**`flutter analyze`'s own last line:** `No issues found! (ran in 0.8s)`

## 2. The relation pass leaked into vehicular studies

Root cause: `Net::from_extract`/`from_extract_file` called
`squares::assemble_relations` unconditionally, regardless of variant —
Pass 2 already skipped the resulting `Area` ways for a car network, but the
relation-flattening step itself, and its `relation_square_unchainable` log
rows, ran anyway.

Fixed at the top of both functions: `params.variant != GraphVariant::Pedestrian`
now returns straight from `Net::from_ways` on the plain way list, never
touching `relations` at all (the streaming loader's own `on_relation`
closure is a no-op for a vehicular build, so it costs nothing to parse
either). A new regression test
(`vehicular_never_sees_relations_even_when_unchainable`) feeds a
deliberately unchainable relation into a vehicular study and asserts zero
`R-AREA` rows.

**Vehicular byte-identity, both files, against a fresh detached worktree of `main` @ `2cfb236`:**

| file | segments | `results_vehicular.csv/geojson` | `segments.dxf` | `summary_stats.csv` | `cleaning_log.csv` (sorted) | `cleaning_marks.json` (sorted) |
|---|---|---|---|---|---|---|
| singapore.json | 74,655 (both) | byte-identical | byte-identical | byte-identical | 400/400 rows, identical | 399/399 marks, identical |
| barcelona.json (136 relations) | 4,398 (both) | byte-identical | byte-identical | byte-identical | **24/24 rows, identical** | 23/23 marks, identical |

Barcelona's cleaning log is 24 rows on both sides now — the 29 the owner
found (24 + 5 leaked `relation_square_unchainable` rows) no longer happens.

## 3. No report was committed; four tests were skipped

This file, plus the PDF, is committed this step (`docs/walkable-step2-2026-09.md`).
The four tests:

- `s2_determinism_same_input_twice_gives_identical_rows_and_ids` — runs the
  same extract through `run_study` twice, asserts the `R-AREA` log rows and
  every synthetic id routed into the final network are identical, in order.
- `s2_concave_square_end_to_end_falls_back_to_scanline_midpoint` — the same
  "C" bracket geo.rs's own unit test uses, run through the FULL pipeline:
  one entry, no interior line, and the resulting spoke must say "star to
  scanline midpoint", never "star to centroid".
- `s2_synthetic_segment_does_not_perturb_v1b_in_study_numbers` — a
  crossroads with three arms unrelated to a square 1,000 m down its fourth
  arm; a far piece (70 km away) is reachable ONLY via that square's own
  spoke. Asserts the merged component is kept (not dropped as outside the
  study), the far piece's segment survives, and the three unrelated arms'
  own per-segment analysis values do not move by a single bit whether or
  not the far piece is attached. (First attempt measured the arm that
  itself touches the square — its segmentation legitimately changes when a
  new junction lands on it, which is correct behaviour, not a bug; the
  fixture was redesigned to measure arms the square never touches.)
- `s2_f1g_and_6b_unperturbed_by_an_unrelated_square` — the exact
  `fix6b_sidewalk_orphan_reconnection` fixture plus an unrelated square 10 km
  away with its own unserved entry; asserts every original F1g/6b assertion
  still holds and that no log row mentioning "shadow" ever carries a
  synthetic (negative) way id.

73 ss-core tests now (was 65 at step 2's stop).

## 4. Relations with several outer rings, or members stored backwards

`chain_ring` (singular) tried to force every outer member of a relation
into ONE chain and gave up the moment nothing extended it — which is
exactly what happens when a relation legitimately has more than one
disjoint outer ring (an archipelago of paved sections grouped under one
relation, which OSM data does have). Rewrote it as `chain_rings` (plural):
greedily closes as many rings as the members actually form, reversing a
piece whenever that is what closes it, and reports what is left over.

Each closed ring gets its own synthetic way; a relation with N rings needs
N disjoint ids, so the id scheme gained a per-ring stride
(`effective_id = relation_id + ring_index * 10_000_000_000`, still negative,
still disjoint from the way-square/other relation-square spaces) —
`square_spoke_id` needed no change, since it already treats a ring's id as
opaque.

**Before → after, real data:**

| city | relations | unchainable before | unchainable after | squares gained |
|---|---|---|---|---|
| Venice | 83 | 1 | **0** | +2 (695 vs 693) |
| Barcelona | 136 | 5 | **0** | +17 (653 vs 636) |
| Tokyo | 17 | 0 | 0 | +0 |

**Why they were unchainable, and why the fix resolves all of them:**
Barcelona's 5 relations produced 17 extra squares between them once
multi-ring chaining ran (≈3.4 rings/relation on average) — the dominant
cause was relations with several disjoint outer rings, not malformed
data or a direction problem `chain_ring` already handled correctly.
Venice's 1 produced 2. With multi-ring support in place, **0 of Venice's
83 and 0 of Barcelona's 136 relations are unchainable today** — I found no
case in this data that needed the direction-reversal fix specifically (it
was already correct before this stop, per the existing chaining test), but
kept and extended that test (`s3_outer_member_stored_in_either_direction_still_closes`)
since the owner named it explicitly. `relations_unchainable` stays a real,
reported number (`s3_partial_relation_emits_the_ring_that_closed_and_logs_the_rest`
covers the case a relation genuinely has a dangling, unconnectable piece),
it is just 0 for every city fetched so far.

## 5. Measure — zero-entrance and edge-sharing squares, no rule applied

Read from a new `square_census` (engine-side; `BuildStats::square_census`,
populated in the pedestrian branch of `Net::from_ways`, never read by
`run_study` or anything that changes behaviour) via a small example binary,
`cargo run --release -p ss-core --example square_census -- extract.json lat lon`.
Per square: area (shoelace formula), perimeter, compactness
(perimeter²/4π·area — 1.0 for a circle, higher the more elongated or
irregular), whether any ring node is a real entry, whether it shares an
edge with another square, and the distance from the ring to the nearest
kept line anywhere in the network (0 once it has a real entry).

"Compact" below means compactness ≤ 2.0 — a circle is 1.0; a plain 2:1
rectangle plaza is ≈1.06; 2.0 comfortably covers an ordinary built square
while excluding the thin, elongated slivers the sliver hypothesis predicts.

| city | squares | zero-entrance | share an edge* | zero-entrance area m² (p10/p50/p90/max) | zero-entrance compactness (p10/p50/p90) | dist to nearest kept line, m (p10/p50/p90/max) | ≥400 m² & compact & ≤10 m |
|---|---|---|---|---|---|---|---|
| Venice | 695 | 66 | 171 (120 pairs) | 41 / 99 / 298 / 12,299 | 1.30 / 1.63 / 2.62 | 0.5 / 0.9 / 2.0 / 6.8 | **1** |
| Barcelona | 653 | 253 | 221 (245 pairs) | 120 / 924 / 2,831 / 30,754 | 1.34 / 3.11 / 6.12 | 1.6 / 2.7 / 5.4 / 72.5 | **34** |
| Tokyo | 214 | 48 | 122 (169 pairs) | 126 / 429 / 1,444 / 5,206 | 1.54 / 3.94 / 10.34 | 1.1 / 2.8 / 9.0 / 24.5 | **2** |
| Singapore | 323 | 83 | 79 (64 pairs) | 57 / 395 / 2,737 / 11,951 | 1.21 / 1.44 / 6.53 | 0.8 / 4.4 / 32.6 / 118.7 (1 unmeasured — no kept line within 200 m) | **14** |

*"share an edge" counts individual squares touching at least one other
square; the engine's own `squares_sharing_an_edge` (in the manifest/§11's
table) counts PAIRS instead — a square adjacent to two neighbours counts
once here and twice there, which is why the two numbers differ.

**Reading it:** most zero-entrance squares ARE small and close to a kept
line (medians well under 1,000 m² and under 5 m) — consistent with the
owner's kerbside-sliver guess. But Barcelona in particular has a real tail:
34 zero-entrance squares clear 400 m², stay reasonably compact, AND sit
within 10 m of a kept line — these read as genuine plazas whose ring simply
follows the kerb rather than sharing a node with the street. The 20 largest
zero-entrance squares per city, by name where OSM has one:

**Venice** (top 5 of 20; full 20 in the attached CSV) — San Basilio Pier
12,299 m² (45.4312, 12.3154, unnamed on the pier itself — likely a large
quay surface, not a square in the pedestrian sense); an unnamed 2,512 m²
ring at 45.4295, 12.3446; Campo della Celestia 1,077 m² (45.4378, 12.3495);
two further unnamed rings (462, 418 m²) near San Marco.

**Barcelona** (top 5 of 20) — Passeig de Lluís Companys 30,754 m² (41.3901,
2.1818); **Plaça de Catalunya 21,099 m²** (41.3870, 2.1700) — the city's
own central square, genuinely disconnected from the street graph in this
data; an unnamed 16,844 m² ring beside it; Plaça del Gas 10,347 m²
(41.3832, 2.1904); Avinguda Diagonal 7,721 m² (41.3921, 2.1415).

**Tokyo** (top 5 of 20) — 新宿サザンテラス (Shinjuku Southern Terrace)
5,206 m² (35.6873, 139.7005); an unnamed 4,999 m²; an unnamed 2,943 m²; an
unnamed 2,163 m²; an unnamed 1,902 m².

**Singapore** (top 5 of 20, from the pre-relation file — plain `area=yes`
ways only) — an unnamed 11,951 m² ring (1.4000, 103.7407); an unnamed
10,252 m²; Leaders Square 9,609 m² (1.3320, 103.6734); two further unnamed
rings (7,435, 6,624 m²).

Full 20-per-city tables and the raw per-square CSVs (`{city}.csv`, all
squares, not just the top 20) are attached alongside the PDF.

## Gate

- `cargo test --release -p ss-core -p ss-ffi`, native and `--target x86_64-apple-darwin`: **73 ss-core + 13 ss-ffi tests, 0 failed**, both targets.
- `flutter analyze`: `No issues found! (ran in 0.8s)`
- `flutter test`, 3 runs: all pass (70 passed / 7 pre-existing skips, unchanged, all 3 runs).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.
- Vehicular byte-identity: singapore.json AND barcelona.json, both fully byte-identical on results/geojson/dxf/summary, sorted cleaning_log/cleaning_marks identical, against a fresh worktree of `main` @ `2cfb236` (see §2 table above).
- `app/` touched only in `overpass.dart`, `regions.dart`, and their two tests (unchanged from step 2 — nothing new added there this stop besides the one-line fix).

## What I did NOT do

- Did not add an adjacency rule for edge-sharing squares — item 5 was measure-only, as asked; the numbers are above for a ruling.
- Did not update `tools/parallel-footway-audit.py` / `tools/walkable-audit.py` for squares (still not asked).
- Did not touch `ss-extracts/build_cells.py` — confirmed again this stop that no such path exists anywhere in this worktree.
- The 20-largest tables above are abbreviated to 5 per city in this document for length; the full 20 are in the attached CSVs and were generated, just not all transcribed into prose here.

## Something I noticed, not asked about

Singapore's zero-entrance census is read from its PRE-relation file — it
still can't see the 27 relation squares reported missing at step 2. Its
own zero-entrance/edge-sharing numbers above are therefore an
undercount relative to what a re-fetch would show, the same caveat step
2's own census table carried forward.

Branch pushed: `walkable`.
