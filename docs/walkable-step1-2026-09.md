# Walkable network — step 1 (engine selection + tags + tests), 20 September 2026

Punchlist P21. Implements `docs/pedestrian-network-2026-09-20.md` §2 (the six
selection fixes), §2's 6b (sidewalk-orphan reconnection), §6's V1 (Venice's
islands), and the two findings step 0 surfaced (`export.rs:284`'s hardcoded
`graph_variant`; the piece-drop rule reporting no length). Pedestrian branch
only — vehicular selection is proven byte-identical below. One test per rule.
`core/ss-core/src/analyze.rs`: 0 lines different from `main`.

**Correction, step 1b (20 Sep): the matrix below was measured blind for
three of four cities, corrected in place.** `ss-cli fetch` wrote the fetched
extract through the engine's 13-field `Tags` struct, so `venice.json`,
`barcelona.json` and `tokyo.json` never carried `footway=`, `indoor=` or
`motorroad=` at all — fixes 1, 5, 6b and the `motorroad` half of fix 2
simply never fired for those three cities' matrix runs below, though the
CODE (reviewed and accepted at `0fef481`) was always correct. `ss-cli
fetch` is fixed, the cities were re-fetched, and every table in this
section is the corrected re-run. The gate, the test list, the per-rule
descriptions and the vehicular byte-identity proof did not depend on any of
this (Singapore's own extract was always complete) and are unchanged below
except where the byte-identity table gained two more additive fields for
**V1b**, this step's other addition — see its own section. 10 rule tests +
1 V1b test, **11 new, 54/54 total.**

## What changed, one rule at a time

| rule | what | where | test |
|---|---|---|---|
| fix 1 | `footway` ∈ {sidewalk, crossing, traffic_island, access_aisle, link} excluded as a duplicate; km reported (`sidewalks_excluded_len_m`); nodes remembered for 6b | `osm.rs` `Selection::ExcludedSidewalk`, `Tags.footway` | `fix1_sidewalks_and_crossings_excluded` |
| fix 2 | trunk/trunk_link in unless `foot=no` or `motorroad=yes` (was `foot=yes`-only) | `osm.rs` `classify()`, `Tags.motorroad` | `fix2_trunk_in_unless_foot_no_or_motorroad` |
| fix 3 | `cycleway` in when `foot` ∈ {yes, designated, permissive}; untagged stays out | `osm.rs` `classify()` | `fix3_cycleway_in_when_tagged_for_foot` |
| fix 4 | "private" decided by `foot` then `access`, never `motor_vehicle`, in this mode | `osm.rs` `is_private_ped()` | `fix4_private_decided_by_foot_not_motor_vehicle` |
| fix 5 | `indoor=yes` / `highway=corridor` excluded regardless of the highway tag | `osm.rs` `classify()`, `Tags.indoor` | `fix5_indoor_and_corridor_excluded` |
| fix 6 | pedestrian's own `induce_junction_r_m` (3, was 12) / `snap_heal_r_m` (2, was 5), applied once at `Params` construction | `model.rs` `Params::for_variant` | `fix6_pedestrian_defaults_are_tighter` |
| 6b | a dead end on a node an excluded sidewalk used to serve gets a 15 m search instead of the mode's normal radius, logged `sidewalk_orphan gap_m=…` | `clean.rs` `induce_junctions`, `graph.rs` `BuildStats.sidewalk_orphan_verts` | `fix6b_sidewalk_orphan_reconnection` |
| V1 | pedestrian keeps every piece ≥ `min_piece_len_m` (500 m default), not just the largest; reports pieces kept, dropped, km dropped | `graph.rs` `Net::keep_pieces_by_length`, `clean.rs` `finalize_topology` | `v1_islands_kept_by_length`, `v1_disjoint_pieces_bitwise_identical` |
| **V1b** | a piece that clears 500 m but touches no part of the study (no edge within `study_radius_m` of the pin) is dropped too and reported as **"outside the study"**, separately from the short-piece count — it cannot change any in-study number | `graph.rs` `PieceKeepResult`, `clean::finalize_topology` (now takes the study pin/radius) | `v1b_piece_outside_study_reported_and_does_not_perturb_in_study_numbers` |
| finding 1 | `manifest.json`'s `graph_variant` now reads `params.variant`, not a literal | `export.rs`, `model.rs` `GraphVariant::as_str` | `manifest_graph_variant_matches_params_not_a_literal` |
| finding 2 | the piece-drop rule reports the km it drops (`components_dropped_length_m`), for both variants, like every other cleaning rule already did | `graph.rs`, `clean.rs` `finalize_topology` | covered by `v1_islands_kept_by_length` and the byte-identity run below (vehicular's own figure: 1,694 km on the Singapore fetch — Johor and Batam, see note) |

`Tags` grows from 13 to 16 fields (`footway`, `indoor`, `motorroad`).
`CleaningSummary` grows by seven fields, all `#[serde(default)]`:
`components_kept`, `components_dropped_length_m`, `components_outside_study`,
`components_outside_study_length_m`, `sidewalks_excluded_len_m`,
`sidewalk_orphans_welded`. `Params` grows by one: `min_piece_len_m`.

## V1b, in full

V1 alone keeps every piece ≥ 500 m of line, wherever it sits in the fetch.
On Singapore's 20 km fetch that means real, distant walkable areas — Johor,
Iskandar Puteri, Batam — get kept and fully analysed even though a study
centred on, say, the CBD will never show them and no in-study number can
depend on a piece with no path to it. `Net::keep_pieces_by_length` now takes
the study pin and radius (projected once, in `run_study_on`/`stage_clean`,
alongside everything else that already needed the zone) and tests each
piece the same way `export::in_study_flags` tests a segment: does any edge's
midpoint fall within `study_radius_m` of the pin? A piece that fails this
but cleared the length floor is dropped and counted separately
(`components_outside_study` / `_length_m`) from the short-piece bucket
(`components_dropped` / `_length_m`) — the owner asked for these kept apart,
and they mean different things: a crumb is noise, a piece outside the study
is real walkable space just not this study's.

Proven with `v1b_piece_outside_study_reported_and_does_not_perturb_in_study_
numbers`: a near piece (touches a 300 m study) and a far piece (1,200 m of
line, 50 km away) in one extract — the far piece is dropped, reported
outside the study with its full length, and does not appear in the
exported segments; the near piece's own analysis is bitwise identical
whether or not the far piece is even in the extract (same technique as
V1's own bitwise test: sorted per-segment tuples of length/node-count/
total-depth/choice, compared by `f64::to_bits`).

## Gate

- `cargo test --release -p ss-core -p ss-ffi`: **54/54**, native.
- Same, `--target x86_64-apple-darwin`: **54/54**.
- `flutter analyze`: no issues.
- `flutter test` ×3: **67 pass / 7 skip**, identical each run (unchanged —
  no app code touched, this step or step 1b).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.

### Vehicular byte-identity proof (re-run for step 1b, `main` at `97ea81d`)

`main` (`97ea81d`, built in a throwaway detached worktree, never touching the
Dropbox tree) vs this branch's `ss-cli`, both on `singapore.json`, vehicular,
study-m 1200, radii 400/800, `cmp` on every output file:

| file | result |
|---|---|
| `results_vehicular.csv` | **identical** |
| `results_vehicular.geojson` | **identical** |
| `segments.dxf` | **identical** |
| `summary_stats.csv` | **identical** |
| `manifest.json` | differs — **only** by 7 new fields (below) |
| `cleaning_log.csv` | differs — row order only (below) |
| `cleaning_marks.json` | differs — row order only (below) |

**`manifest.json`**, structured diff, field by field: the *only* differences
are `cleaning_summary.components_dropped_length_m` (1,694,138.6 — new),
`cleaning_summary.components_kept` (1 — new), `cleaning_summary.
components_outside_study` (0 — new, V1b), `cleaning_summary.
components_outside_study_length_m` (0.0 — new, V1b), `cleaning_summary.
sidewalk_orphans_welded` (0 — new), `cleaning_summary.
sidewalks_excluded_len_m` (0.0 — new), `parameters.min_piece_len_m` (500.0 —
new). Every pre-existing field, including `graph_variant: "vehicular"`
itself, is unchanged. V1b's own two fields are correctly 0 for vehicular
(V1b only ever runs in the pedestrian branch, same as V1). (The 1,694 km
`components_dropped_length_m` figure is finding 2 paying off immediately:
vehicular's own keep-largest-component rule was *already* dropping that
much road, silently, across the whole 20 km Singapore fetch — nobody could
see it until now. It is **Johor and Batam**, not a defect — see below.)

**`cleaning_log.csv` / `cleaning_marks.json`**: sorted, both are identical
between `main` and this branch (`cleaning_marks.json` exactly; `cleaning_
log.csv` exactly once one grid-buffer edge case was tightened — see below).
Unsorted, both differ — and critically, **`main`'s own binary run twice
produces two different unsorted logs too** (confirmed directly). This is
Rust's default `HashMap` per-process hash-seed randomisation reordering
`remove_duplicates`'s `by_pair` iteration, pre-existing in `main`, not
something this branch introduced. One genuine wrinkle was found and fixed
along the way: widening `induce_junctions`'s spatial-grid search buffer to
cover 6b's 15 m orphan radius (needed only in pedestrian mode) was, before
the fix, applied unconditionally — for a vehicular run, where the orphan set
is always empty, this bought nothing but changed which of two exactly-tied
(7.7 m) candidate weld targets got logged first. Now gated on the orphan set
being non-empty, vehicular's grid construction — and its sorted log — is
untouched.

## The four-city matrix, after the fixes AND V1b, at induce-r 3/6/12 (pedestrian) — corrected, step 1b

Study-m 1200, radii 400/800, re-fetched extracts (Venice/Barcelona/Tokyo) and
the unchanged Singapore extract. Vehicular row is the unchanged baseline
(R5.4, one piece kept, by construction — V1b never runs there). "Pieces
kept / short / outside study" separates V1's two drop reasons per the
owner's instruction; "stranded" is short pieces only (V1's original
meaning), "outside-study" is V1b's new bucket.

### Venice

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 109 | 6,937 | 6,961 | 7,058 |
| pieces kept / short / outside study | 1 / 4 / 0 | 2 / 110 / 12 | 2 / 103 / 12 | 2 / 73 / 12 |
| stranded km (short) | 0.586 | 5.040 | 4.424 | 3.352 |
| outside-study km | 0 | 59.074 | 59.260 | 59.832 |
| junctions induced (of which orphan) | 2 (0) | 48 (11) | 72 (11) | 207 (11) |
| sidewalks excluded (fix 1) | — | 3.725 km | 3.725 km | 3.725 km |
| private excluded | 44.0% | 5.3% | 5.3% | 5.3% |

### Barcelona, Ciutat Vella

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 4,398 | 11,945 | 12,032 | 12,185 |
| pieces kept / short / outside study | 1 / 34 / 0 | 2 / 391 / 6 | 2 / 352 / 6 | 2 / 310 / 5 |
| stranded km (short) | 4.245 | 10.333 | 9.840 | 8.886 |
| outside-study km | 0 | 6.438 | 6.438 | 5.559 |
| junctions induced (of which orphan) | 19 (0) | 1,557 (1,498) | 1,620 (1,491) | 1,720 (1,487) |
| sidewalks excluded (fix 1) | — | 520.960 km | 520.960 km | 520.960 km |
| private excluded | 8.2% | 4.7% | 4.7% | 4.7% |

### Tokyo, Shibuya

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 13,593 | 18,701 | 18,739 | 18,834 |
| pieces kept / short / outside study | 1 / 22 / 0 | 2 / 195 / 2 | 2 / 184 / 2 | 1 / 169 / 2 |
| stranded km (short) | 2.874 | 11.601 | 10.894 | 9.875 |
| outside-study km | 0 | 2.783 | 2.783 | 2.783 |
| junctions induced (of which orphan) | 83 (0) | 511 (461) | 545 (460) | 653 (451) |
| sidewalks excluded (fix 1) | — | 210.843 km | 210.843 km | 210.843 km |
| private excluded | 0.4% | 0.4% | 0.4% | 0.4% |

### Singapore

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 74,655 | 176,286 | 176,856 | 178,776 |
| pieces kept / short / outside study | 1 / 1,173 / 0 | 1 / 5,108 / 252 | 1 / 4,958 / 245 | 1 / 4,461 / 223 |
| stranded km (short) | 1,694.139 | 286.679 | 277.455 | 256.126 |
| outside-study km | 0 | 2,759.810 | 2,754.835 | 2,738.447 |
| junctions induced (of which orphan) | 329 (0) | 2,691 (2,015) | 3,124 (2,013) | 4,652 (2,012) |
| sidewalks excluded (fix 1) | — | 605.390 km | 605.390 km | 605.390 km |
| private excluded | 14.5% | 11.4% | 11.4% | 11.4% |

Singapore's own **223 pieces / 2,738 km outside a 1,200 m study** (r=12)
independently reproduces the shape of the architect's own measurement
against a 10 km study circle (206 pieces / 2,658 km) — a smaller study
radius should and does exclude somewhat more, in the same direction and the
same order of magnitude. **This is Johor, Iskandar Puteri and Batam** —
real walkable networks across the strait that a 20 km fetch reaches but a
1,200 m study never will.

`sidewalks_excluded_len_m` (fix 1's own km, corrected): Venice 3.7 km,
Barcelona 521.0 km, Tokyo 210.8 km, Singapore 605.4 km (largest in absolute
terms, but over a 20 km fetch against the other three's 3 km — not
comparable per km² without normalising, which this report does not do), at
every induce-r (fix 1 runs before welding, so it does not move with the
sweep). The version of this table in step 1's first pass showed 0 km for
Venice, Barcelona and Tokyo and concluded from it that "European OSM
mapping practice generally does not draw sidewalks as separate ways" —
that conclusion is **withdrawn**; see the step 1b correction note above and
`docs/walkable-step0-2026-09.md`'s own correction. What the corrected
numbers do show cleanly: Barcelona and Tokyo are not light cases of this
problem, each on the order of hundreds of km within a single 3 km fetch —
only Venice's own local tagging style is genuinely sparse.

## What this means

**V1 is doing exactly what the owner asked, once it can see the real
tags.** Venice keeps 2 pieces in-study (Barcelona 2, Tokyo 1–2, Singapore
1) — smaller than step 1's first, blind pass reported (which had inflated
segment counts everywhere from uncaught sidewalk duplicates). The islands
V1 was built for (Giudecca, Murano, San Giorgio) sit outside this
particular 1,200 m Venice study pin's own reach and now correctly report
as **outside the study** (12 pieces, ~59 km, unchanged across the r sweep)
rather than being silently kept and analysed as before V1b — this is the
clean before/after V1b was built to produce, not a regression: V1 alone
would have kept and analysed all of them at every radius; V1 + V1b keeps
only what the study can see and says exactly how much real space it set
aside and why.

**Fix 1 is now doing real, heavy work everywhere except Venice.** Venice's
own sidewalk tagging is genuinely light (3.7 km) — a real difference in
local mapping style, not a bug this time (cross-checked against the raw
`footway=sidewalk`/`crossing` counts directly). Barcelona (521 km) and
Tokyo (211 km) are not light cases; segment counts collapse hard from step
1's uncorrected numbers once the duplicates are actually excluded (Barcelona
in-study: 2,936–2,978 now vs 7,326–7,370 blind; Tokyo in-study: 2,905–2,951
now vs 5,297–5,362 blind) — job 1 of fix 1 was always this, and it could
not do it while the file it was reading had no `footway=` tag on any way.

**6b tracks fix 1's real exclusions now, not zero.** `sidewalk_orphans_
welded` is 11 (Venice), 1,487–1,498 (Barcelona), 451–461 (Tokyo),
2,012–2,015 (Singapore) — no longer artificially zero for three of four
cities. The orphan radius (15 m, fixed) still does not move with the
induce-r sweep, as designed.

**Outside-study km is stable across the induce-r sweep, stranded km is
not** — welding changes what counts as a short crumb (more welds at higher
r rescue small fragments before the length filter runs) but has no effect
on whether a genuinely large, distant piece touches the study circle, which
depends only on geometry. This is the expected shape and a useful
cross-check that the two buckets are independent, as designed.

## The parallel-footway audit (`tools/parallel-footway-audit.py`)

The brief's fix-1 "known limit": a sidewalk drawn as plain `highway=footway`
with **no** `footway=` subtype cannot be told from a real independent path
by tag — fix 1 only catches the tagged cases above. `tools/parallel-
footway-audit.py` answers by geometry instead: resamples every kept,
untagged-subtype footway every 5 m and checks whether each sample point
falls within 15 m of a kept street (a 25 m spatial grid keeps this to
under 25 s even on Singapore's full extract); a footway with more than 70%
of its samples that close counts as parallel.

| city | parallel km (ways) | of kept untagged-subtype footway | % |
|---|---|---|---|
| Venice | 2.6 km (60 ways) | 44.6 km | 5.9% |
| Barcelona | 27.9 km (1,518 ways) | 149.7 km | 18.6% |
| Tokyo | 41.0 km (1,104 ways) | 125.0 km | 32.8% |
| Singapore | 2,887.4 km (24,179 ways) | 4,521.5 km | **63.9%** |

Singapore is the number that matters most here: even after fix 1 removes
every explicitly-tagged sidewalk and crossing, **almost two-thirds of what
is left over still runs parallel to a street** by geometry — Singapore's
untagged-subtype problem is bigger than its tagged one. Venice's 5.9% says
the opposite: its remaining "independent" footways mostly are independent.
This is the number the guide should show per city, not a single global
estimate.

## What I did NOT do

Squares (S2/S3), app plumbing, the estimator factor, and the user guide are
steps 2–4, not started. `min_piece_len_m` (500 m) and the sidewalk-orphan
radius (15 m, fixed) are both taken directly from the brief; neither was
re-tuned or second-guessed here. `parallel-footway-audit.py`'s 15 m/70%
thresholds are the brief's own numbers, not re-tuned.

## Anything I think is wrong, or worth a second look

- Same open question as step 1's first pass: is the parallel-footway number
  meant to appear automatically in a future matrix report, or purely as
  step-4 guide content? Built now as a standalone script per the direct
  instruction; not wired into `ss-cli` or the matrix runner.
- `ss-extracts/build_cells.py` (read-only check, as asked): it keeps every
  tag already — `self.ways.append((w.id, refs, {t.k: t.v for t in w.tags}))`
  (line 55) captures the full tag set from osmium directly, and the full
  dict is written unfiltered into each cell's JSON (line 109). The
  pre-built Philippine region cells are not affected by the `ss-cli fetch`
  bug and need no regeneration.
- I have not independently re-derived that the Singapore vehicular
  1,694 km figure is specifically Johor/Batam (recorded per instruction,
  not re-verified against a map here) — if the owner wants that checked
  directly against the coordinates in `cleaning_log.csv`, it is a short
  follow-up, not done in this step.
