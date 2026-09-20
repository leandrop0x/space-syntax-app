# Walkable network — step 1c (F1g, shadow footways), 20 September 2026

Punchlist P21. Implements F1g per `docs/pedestrian-network-2026-09-20.md` §8
(owner's ruling): in the walkable network, a kept plain footway (no
`footway=` subtype) that shadows a kept motor street by the same geometric
test as `tools/parallel-footway-audit.py` IS that street's sidewalk, tagged
or not. Pedestrian branch only. `core/ss-core/src/analyze.rs` and `app/`:
0 lines different from `main`.

**Correction, step 1d (20 Sep): the shadowed street must itself be IN the
walkable network — reversed back from step 1c's tag-class test.** Step 1c's
first version gated the street index on `classify() == Include`, found this
"undercounted" against `tools/parallel-footway-audit.py`, and switched to a
tag-class test (`is_motor_street` alone). That was wrong: it makes a
footway beside a motorway, a `foot=no` trunk, or an `access=no` road "shadow"
a street that has no centreline in the network to stand for — Piazzale
Roma's own roadways are `access=no`, so the walkable network already drops
them, and the tag-class version then dropped their pavements too, leaving
the gateway to Venice a void that 6b cannot reconnect (there is no street
left to weld to). **This document is corrected in place**: the design
section, every number in the engine-vs-audit table, the on/off matrix, and
the Venice finding all reflect the classify()-gated version now shipped.
See §"Why the first diagnosis was wrong" below for what the apparent
20–40% gap actually was.

## Design — why this lives in the builder, not `classify()`

`classify()` decides one way's fate from its own tags alone — it has no way
to know what any OTHER way's geometry looks like, and F1g's whole premise
("does this footway run near a street") needs the entire network's kept-
street geometry before a single footway can be judged. Per the brief's own
instruction, this is built as an extra pass in `graph.rs`'s builder, not as
new logic in `classify()`, which is untouched by F1g entirely.

Concretely, `Net::from_ways` now runs up to three passes over the same ways
(pedestrian mode; vehicular still runs the original two, unaffected):

- **Pass 0:** index every kept motor-street segment into a level-aware
  spatial grid (`ShadowGrid`), mirroring `tools/parallel-footway-audit.py`'s
  own method exactly (5 m resampling, same radius/fraction). "Kept motor
  street" means `osm::classify(w, params) == Selection::Include` (respecting
  the study's own `include_private_roads`) **AND** `osm::is_motor_street`
  (the tag-class list, to exclude footway/path/pedestrian/etc. from
  counting as a "street" at all) — a street this build does not keep has no
  centreline to stand for its space, so it cannot be shadowed.
- **Pass 1 (existing, extended):** `classify()` runs as before; for a
  footway it accepted as `Include`, the builder tests it against Pass 0's
  grid and downgrades it to `Selection::ExcludedShadowFootway` — a sibling
  of `ExcludedSidewalk` — when it shadows a street for more than
  `shadow_footway_frac` of its own length. This geometric check runs once
  per candidate footway here and the decision is remembered by way id
  (`shadow_excluded_way_ids`), not recomputed in Pass 2 — the check is not
  free on a 20 km fetch.
- **Pass 2 (existing):** unchanged, except it consults Pass 1's remembered
  decision before building edges.

**Exemptions**, applied to the footway candidate and to each street segment
respectively:
- The footway itself is on a bridge or in a tunnel, or otherwise not at
  ground level (`osm::level_of != 0`) — never a sidewalk to anything, exempt
  outright before any geometry runs.
- A street segment at a level different from the footway's never counts as
  "near" it — an elevated road or an underpass does not turn the sidewalk
  underneath/above it into its own.
- `highway=steps` is not `highway=footway`, so it was never a candidate to
  begin with — the brief's own exemption is satisfied by construction, not
  by a special case.
- **(Step 1d)** The street itself is excluded from THIS walkable build for
  any reason `classify()` already tracks — private access, `foot=no`, a
  `foot=no`/`motorroad=yes` trunk, or simply not a walkable-selectable
  class at all (a motorway, always) — is exempt from being a "street to
  shadow." Its footway, if one runs beside it, is not a duplicate; it IS
  the walkable space there.

6b reconnects exactly as it does for fix 1: a shadow-excluded footway's
nodes join the same orphan set, so a real spur that only ever reached the
network through it gets the same 15 m weld search.

## New `Params` / `CleaningSummary` fields

`Params`: `shadow_footway_r_m` (15.0), `shadow_footway_frac` (0.70),
`exclude_shadow_footways` (`true` — the app exposes a per-study switch in
step 3; `ss-cli run --no-shadow-footways` for now).
`CleaningSummary`: `shadow_footways_excluded_len_m`,
`shadow_footways_excluded_ways`.

## Tests (5 total, 59/59)

| test | proves |
|---|---|
| `f1g_shadow_footway_excluded_and_spur_reconnects` | a footway running the length of a street at constant 5 m offset is excluded; a real spur that only reached the network through it is welded back onto the street by 6b |
| `f1g_footway_crossing_at_right_angles_kept` | a footway merely CROSSING a street (near it for 30% of its own length, not 70%) is not its sidewalk |
| `f1g_footway_on_a_bridge_kept` | geometrically identical to the shadow case above, but `bridge=yes` — exempt outright |
| `f1g_footway_beside_pedestrian_street_kept` | only MOTOR streets can be shadowed; a footway beside a `highway=pedestrian` street is untouched |
| `f1g_shadowed_street_must_itself_be_kept` (step 1d) | a footway beside an `access=no` road (no centreline in the network) is KEPT; the same footway beside the same road WITHOUT the restriction is excluded |

## Gate

- `cargo test --release -p ss-core -p ss-ffi`: **59/59**, native and
  `--target x86_64-apple-darwin`.
- `flutter analyze`: no issues. `flutter test` ×3: **67 pass / 7 skip**,
  unchanged (no app code touched).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.

### Vehicular byte-identity proof (`main` at `147299e`)

Same method as every prior step: throwaway detached worktree, `singapore.
json`, vehicular, study-m 1200, radii 400/800, `cmp` on every output file.

| file | result |
|---|---|
| `results_vehicular.csv` / `.geojson` / `segments.dxf` / `summary_stats.csv` | **identical** |
| `manifest.json` | differs — **only** by the same 6 additive fields as before (below) |
| `cleaning_log.csv` / `cleaning_marks.json` | differ — row order only (confirmed via structured JSON comparison, not raw `sort`, which does not mean anything on a single-blob JSON file) |

`manifest.json`'s only differences: `cleaning_summary.shadow_footways_
excluded_len_m` (0.0), `cleaning_summary.shadow_footways_excluded_ways`
(0), `parameters.exclude_shadow_footways` (true), `parameters.
shadow_footway_frac` (0.7), `parameters.shadow_footway_r_m` (15.0) — plus
the four fields step 1b already added, still present and unchanged. F1g's
own fields are correctly 0/inert for vehicular; step 1d changed no field
names or shapes, only which streets get indexed for a pedestrian run.

## Engine vs `tools/parallel-footway-audit.py`, per city (step 1d numbers)

The brief's own requirement: agree within 2%. Both sides now apply the
SAME definition of "kept motor street" (`classify_ped_include` in the
Python script mirrors `osm::classify`'s pedestrian decision) and the same
level/bridge/tunnel exemptions.

| city | engine | audit script | agreement |
|---|---|---|---|
| Venice | 1.572 km, 43 ways | 1.6 km, 43 ways | **1.75%** |
| Barcelona | 22.538 km, 1,293 ways | 22.7 km, 1,292 ways | **0.71%** |
| Tokyo | 29.980 km, 753 ways | 29.9 km, 752 ways | **0.27%** |
| Singapore | 2,697.527 km, 21,736 ways | 2,699.6 km, 21,673 ways | **0.08%** |

All four comfortably inside 2%, ways counts matching almost exactly.
Against the architect's own independent measure (a separate, cruder
implementation, `shadow_check.py`, no level matching): the owner's
expectation was "about 1.6 / 23.0 / 30.7 / 2,730 km"; this engine landed at
1.572 / 22.538 / 29.980 / 2,697.5 — each a few percent lower, exactly as
expected from having level-matching where the reference measure does not.

## Why the first diagnosis was wrong

Step 1c's report claimed the `classify()`-gated version "undercounted
every city's shadow footways by 20–40%" against the audit script, and used
that as the reason to switch to the tag-class test. That comparison
conflated two independent changes at once:

1. **The real, isolated effect of `classify()`-gating** (holding
   everything else constant — both sides level-aware): Venice 1.930 →
   1.572 km (**18.5%** lower), Barcelona 24.662 → 22.538 km (**8.6%**
   lower), Tokyo 31.750 → 29.980 km (**5.6%** lower), Singapore 2,778.475
   → 2,697.5 km (**2.9%** lower). This is the true cost of gating, and it
   matches the architect's own independent measure of "3–18%" almost
   exactly.
2. **The audit script's own missing level exemption**, fixed in step 1c
   alongside the (wrong) gating change, which was the LARGER contributor
   to the original 20–40%/12–26% figures reported at the time. Testing the
   `classify()`-gated engine against the OLD, non-level-aware script (as
   step 1c's first version effectively did) mixes both effects together
   and overstates the gating choice's own impact by roughly 2–3×.

Isolating the two before changing anything else (as instructed) shows the
gating decision itself was never the 20–40% problem step 1c thought it
was — it is a real, moderate, and now correctly-applied effect matching
the owner's own reference measurement.

## The four-city matrix, F1g on vs off, at induce-r 3/6/12 (pedestrian) — step 1d numbers

Study-m 1200, radii 400/800. Vehicular row unaffected (F1g is pedestrian
branch only), shown once per city as the baseline.

### Venice

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 109 | 6,937 | 6,860 | 6,961 | 6,881 | 7,058 | 6,979 |
| shadow excluded | — | 0 | 1.57 km (43) | 0 | 1.57 km (43) | 0 | 1.57 km (43) |
| pieces kept/short/outside | 1/4/0 | 2/110/12 | 2/115/12 | 2/103/12 | 2/108/12 | 2/73/12 | 2/78/12 |
| junctions induced (orphan) | 2 (0) | 48 (11) | 50 (13) | 72 (11) | 74 (13) | 207 (11) | 208 (13) |

### Barcelona, Ciutat Vella

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 4,398 | 11,945 | 10,172 | 12,032 | 10,234 | 12,185 | 10,297 |
| shadow excluded | — | 0 | 22.54 km (1,293) | 0 | 22.54 km (1,293) | 0 | 22.54 km (1,293) |
| pieces kept/short/outside | 1/34/0 | 2/391/6 | 1/398/7 | 2/352/6 | 1/368/7 | 2/310/5 | 1/341/7 |
| junctions induced (orphan) | 19 (0) | 1,557 (1,498) | 817 (769) | 1,620 (1,491) | 867 (768) | 1,720 (1,487) | 936 (767) |

### Tokyo, Shibuya

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 13,593 | 18,701 | 17,176 | 18,739 | 17,207 | 18,834 | 17,294 |
| shadow excluded | — | 0 | 29.98 km (753) | 0 | 29.98 km (753) | 0 | 29.98 km (753) |
| pieces kept/short/outside | 1/22/0 | 2/195/2 | 3/230/2 | 2/184/2 | 3/221/2 | 1/169/2 | 2/206/2 |
| junctions induced (orphan) | 83 (0) | 511 (461) | 408 (372) | 545 (460) | 432 (371) | 653 (451) | 527 (365) |

### Singapore

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 74,655 | 176,286 | 122,487 | 176,856 | 122,893 | 178,776 | 124,624 |
| shadow excluded | — | 0 | 2,697.53 km (21,736) | 0 | 2,697.53 km (21,736) | 0 | 2,697.53 km (21,736) |
| pieces kept/short/outside | 1/1,173/0 | 1/5,108/252 | 1/6,197/296 | 1/4,958/245 | 1/6,071/290 | 1/4,461/223 | 1/5,591/267 |
| junctions induced (orphan) | 329 (0) | 2,691 (2,015) | 6,248 (5,751) | 3,124 (2,013) | 6,548 (5,747) | 4,652 (2,012) | 7,738 (5,741) |

## Venice is NOT untouched — confirmed again under step 1d, smaller now

The brief's §8 said, in the same breath as proposing F1g: *"Venice is
untouched by construction (it has no motor streets to shadow)."* Measured
directly under the corrected (classify()-gated) rule, at every induce-r,
it still is not — smaller than step 1c's first (wrong) measurement, but
real:

| | off | on | difference |
|---|---|---|---|
| network segments (r=3) | 6,937 | 6,860 | −77 |
| shadow-excluded | 0 | 1.57 km, 43 ways | — |

Venice's 3 km fetch holds Piazzale Roma and the Ponte della Libertà — real,
kept motor streets, not excluded by anything `classify()` tracks — so F1g
correctly fires there even under the stricter, corrected definition. The
architect's own review confirmed this independently: "the coder was right
to say so rather than bend the rule." Nothing further to reconcile here;
the brief's characterisation of Venice was wrong, not the measurement.

## What I did NOT do

Squares (S2/S3), app plumbing, the estimator factor, and the user guide are
steps 2–4, not started. `shadow_footway_r_m`/`_frac` (15 m / 70%) are the
brief's own numbers, not re-tuned.

## Anything I think is wrong, or worth a second look

- **My own step 1c diagnosis was wrong**, corrected above: the
  `classify()`-gated street index was never a 20–40% problem on its own:
  most of that gap was the audit script's own missing level exemption,
  fixed at the same time and conflated with the gating change in the
  original comparison. Recorded so the same mistake (testing two changes
  at once against a single before/after number) is not repeated.
- Singapore's F1g effect is still enormous in absolute terms (2,697 km at
  r=3, roughly 30% of the pedestrian network's total segments) even after
  narrowing to streets the network actually keeps. Worth a sanity look at
  the map before this ships, same as the welds.
