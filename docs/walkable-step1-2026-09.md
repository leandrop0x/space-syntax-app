# Walkable network — step 1 (engine selection + tags + tests), 20 September 2026

Punchlist P21. Implements `docs/pedestrian-network-2026-09-20.md` §2 (the six
selection fixes), §2's 6b (sidewalk-orphan reconnection), §6's V1 (Venice's
islands), and the two findings step 0 surfaced (`export.rs:284`'s hardcoded
`graph_variant`; the piece-drop rule reporting no length). Pedestrian branch
only — vehicular selection is proven byte-identical below. One test per rule,
10 new tests, 53/53 total. `core/ss-core/src/analyze.rs`: 0 lines different
from `main`.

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
| finding 1 | `manifest.json`'s `graph_variant` now reads `params.variant`, not a literal | `export.rs`, `model.rs` `GraphVariant::as_str` | `manifest_graph_variant_matches_params_not_a_literal` |
| finding 2 | the piece-drop rule reports the km it drops (`components_dropped_length_m`), for both variants, like every other cleaning rule already did | `graph.rs`, `clean.rs` `finalize_topology` | covered by `v1_islands_kept_by_length` and the byte-identity run below (vehicular's own figure: 1,694 km on the Singapore fetch — see note) |

`Tags` grows from 13 to 16 fields (`footway`, `indoor`, `motorroad`).
`CleaningSummary` grows by five fields, all `#[serde(default)]`:
`components_kept`, `components_dropped_length_m`, `sidewalks_excluded_len_m`,
`sidewalk_orphans_welded`. `Params` grows by one: `min_piece_len_m`.

## Gate

- `cargo test --release -p ss-core -p ss-ffi`: **53/53**, native.
- Same, `--target x86_64-apple-darwin`: **53/53**.
- `flutter analyze`: no issues.
- `flutter test` ×3: **67 pass / 7 skip**, identical each run (unchanged from
  before step 1 — no app code touched).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.

### Vehicular byte-identity proof

`main` (`793a7f3`, built in a throwaway detached worktree, never touching the
Dropbox tree) vs this branch's `ss-cli`, both on `singapore.json`, vehicular,
study-m 1200, radii 400/800, `cmp` on every output file:

| file | result |
|---|---|
| `results_vehicular.csv` | **identical** |
| `results_vehicular.geojson` | **identical** |
| `segments.dxf` | **identical** |
| `summary_stats.csv` | **identical** |
| `manifest.json` | differs — **only** by 5 new fields (below) |
| `cleaning_log.csv` | differs — row order only (below) |
| `cleaning_marks.json` | differs — row order only (below) |

**`manifest.json`**, structured diff, field by field: the *only* differences
are `cleaning_summary.components_dropped_length_m` (1,694,138.6 — new),
`cleaning_summary.components_kept` (1 — new), `cleaning_summary.
sidewalk_orphans_welded` (0 — new), `cleaning_summary.
sidewalks_excluded_len_m` (0.0 — new), `parameters.min_piece_len_m` (500.0 —
new). Every pre-existing field, including `graph_variant: "vehicular"`
itself, is unchanged. (The 1,694 km figure is finding 2 paying off
immediately: vehicular's own keep-largest-component rule was *already*
dropping that much road, silently, across the whole 20 km Singapore fetch —
nobody could see it until now.)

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

## The four-city matrix, after the fixes, at induce-r 3/6/12 (pedestrian)

Study-m 1200, radii 400/800, same four extracts as step 0. Vehicular row is
the unchanged baseline (R5.4, one piece kept, by construction).

### Venice

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 109 | 8,545 | 8,581 | 8,706 |
| pieces kept / dropped | 1 / 4 | 14 / 98 | 14 / 91 | 14 / 62 |
| stranded km | 0.586 | 4.834 | 4.120 | 3.072 |
| junctions induced (of which orphan) | 2 (0) | 38 (0) | 62 (0) | 195 (0) |
| private excluded | 44.0% | 5.2% | 5.2% | 5.2% |

### Barcelona, Ciutat Vella

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 4,398 | 34,574 | 34,668 | 34,758 |
| pieces kept / dropped | 1 / 34 | 3 / 176 | 3 / 160 | 3 / 140 |
| stranded km | 4.245 | 4.638 | 4.454 | 4.075 |
| junctions induced (of which orphan) | 19 (0) | 148 (0) | 246 (0) | 380 (0) |
| private excluded | 8.2% | 2.6% | 2.6% | 2.6% |

### Tokyo, Shibuya

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 13,593 | 27,029 | 27,090 | 27,222 |
| pieces kept / dropped | 1 / 22 | 4 / 95 | 4 / 85 | 4 / 70 |
| stranded km | 2.874 | 5.366 | 5.015 | 4.388 |
| junctions induced (of which orphan) | 83 (0) | 89 (0) | 159 (0) | 349 (0) |
| private excluded | 0.4% | 0.4% | 0.4% | 0.4% |

### Singapore

| | vehicular | ped r=3 | ped r=6 | ped r=12 |
|---|---|---|---|---|
| segments | 74,655 | 208,306 | 208,822 | 210,327 |
| pieces kept / dropped | 1 / 1,173 | 253 / 5,108 | 246 / 4,958 | 224 / 4,461 |
| stranded km | 1,694.139 | 286.679 | 277.455 | 256.126 |
| junctions induced (of which orphan) | 329 (0) | 2,691 (2,015) | 3,124 (2,013) | 4,652 (2,012) |
| private excluded | 14.5% | 11.4% | 11.4% | 11.4% |

`sidewalks_excluded_len_m` (fix 1's own km): **0 for Venice, Barcelona and
Tokyo; 605.4 km for Singapore**, at every induce-r (fix 1 runs before
welding, so it does not move with the radius sweep). This is not a bug: the
raw extracts for Venice/Barcelona/Tokyo carry no `footway=sidewalk/crossing/
traffic_island/access_aisle/link` tagging at all (checked directly against
each city's own `walkable-audit.py` table from step 0 — none show that
class, unlike Singapore's 419 km `footway=sidewalk` + 179 km `footway=
crossing`). European OSM mapping practice generally does not draw sidewalks
as separate ways; Singapore's community does. Fix 1 is correct to find
nothing to exclude where there is nothing tagged — the guide should say so
plainly, per the brief's own "known limit" note, so nobody reads a 0 as the
rule failing to run.

## What this means

**V1 is doing exactly what the owner asked.** Before step 1, pedestrian
Venice kept 1 piece (same as vehicular's rule); now it keeps **14** —
Giudecca, Murano, San Giorgio and the rest of what §6 named, each analysed
within itself. Barcelona (3) and Tokyo (4) also gain real pieces beyond the
core, smaller effects consistent with less lagoon-shaped geography.
Singapore's 224–253 kept pieces reflect its 20 km fetch radius picking up
many genuinely separate walkable areas (small islands, resorts, parks) that
a purely node-shared graph never joins to the mainland — not a defect, the
expected shape of a big, loosely-connected extract.

**Induce-r's effect on stranded km runs the *opposite* direction from piece
count.** Fewer pieces dropped at higher r (welding rescues small fragments
before the piece filter runs) but the total *km* stranded also falls at
higher r for three of four cities — Venice most sharply (4.83 km at 3 m to
3.07 km at 12 m). Barcelona and Tokyo show the same shape, more mildly.
Singapore is the outlier in absolute terms (256–287 km) but that is ~2.5–2.9%
of its ~10,000 km pedestrian network — proportionally smaller than Venice's
own ratio. None of this argues against 3 m as the default (the brief's own
concern — canal-crossing welds — is about false positives, not stranded
km); it is additional context for the owner's eye on the welds themselves,
not a case either way on its own.

**6b only ever fires where fix 1 excluded something** — confirmed directly:
`sidewalk_orphans_welded` is 0 for every city except Singapore, tracking
`sidewalks_excluded_len_m` exactly. The orphan radius (15 m, fixed) does not
move with the induce-r sweep, by design — Singapore's orphan count stays at
2,012–2,015 across all three r values while the *non*-orphan induced count
rises from 676 (r=3) to 2,640 (r=12), exactly as the two rules are meant to
operate independently.

## What I did NOT do

Squares (S2/S3), app plumbing, the estimator factor, and the user guide are
steps 2–4, not started. `min_piece_len_m` (500 m) and the sidewalk-orphan
radius (15 m, fixed) are both taken directly from the brief; neither was
re-tuned or second-guessed here.

## Anything I think is wrong, or worth a second look

- The brief's fix 1 asked for one more diagnostic beyond exclusion +
  km-reported: "count 'footway parallel to a kept street within 15 m for
  >70% of its length' and show the number" — framed under "known limit, say
  it in the guide." I read this as step 4's user-guide content (a *guide*
  says so), not a step-1 engine feature, and did not build it — flagging so
  it isn't silently dropped rather than silently deviated from. If it's
  meant to run automatically inside the matrix report before step 4, say so
  and I will add it as an external audit script (like `walkable-audit.py`),
  not new engine code.
- `components_dropped_length_m`'s vehicular figure for Singapore (1,694 km,
  visible for the first time in this step) is large enough that the owner
  may want to know what it actually is before step 2 — likely short,
  disconnected road fragments scattered across a 20 km fetch (driveways,
  gated-community stubs, an island the ferry serves) rather than one
  contiguous mistake, but this report does not investigate which.
