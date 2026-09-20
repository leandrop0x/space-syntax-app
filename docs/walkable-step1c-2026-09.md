# Walkable network — step 1c (F1g, shadow footways), 20 September 2026

Punchlist P21. Implements F1g per `docs/pedestrian-network-2026-09-20.md` §8
(owner's ruling): in the walkable network, a kept plain footway (no
`footway=` subtype) that shadows a kept motor street by the same geometric
test as `tools/parallel-footway-audit.py` IS that street's sidewalk, tagged
or not. Pedestrian branch only. `core/ss-core/src/analyze.rs` and `app/`:
0 lines different from `main`.

## Design — why this lives in the builder, not `classify()`

`classify()` decides one way's fate from its own tags alone — it has no way
to know what any OTHER way's geometry looks like, and F1g's whole premise
("does this footway run near a street") needs the entire network's kept-
street geometry before a single footway can be judged. Per the brief's own
instruction, this is built as an extra pass in `graph.rs`'s builder, not as
new logic in `classify()`, which is untouched by F1g entirely.

Concretely, `Net::from_ways` now runs up to three passes over the same ways
(pedestrian mode; vehicular still runs the original two, unaffected):

- **Pass 0 (new):** index every kept motor-street segment (`osm::
  is_motor_street` — the same VEH list vehicular selection already uses,
  plus untyped/alley service) into a level-aware spatial grid
  (`ShadowGrid`), mirroring `tools/parallel-footway-audit.py`'s own method
  exactly (5 m resampling, same radius/fraction).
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

**One thing this forced that was not obvious going in:** "a kept MOTOR
street" cannot mean "a street `classify()` actually included in THIS
pedestrian build" — it has to mean the tag-class test alone
(`is_motor_street`), independent of private-access exclusion or fix 2's
trunk conditional. A private gated-community street or a `foot=no` trunk
road still has a physical roadway, and a footway running alongside it is
still that road's sidewalk whether or not this particular study chose to
show the road itself. Gating the street index on `classify()` (the first
version, matching how fix 1 and 6b already gate on it) undercounted every
city's shadow footways by 20–40% against `tools/parallel-footway-audit.py`
— found by chasing exactly that disagreement down, not assumed in advance.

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

6b reconnects exactly as it does for fix 1: a shadow-excluded footway's
nodes join the same orphan set, so a real spur that only ever reached the
network through it gets the same 15 m weld search.

## New `Params` / `CleaningSummary` fields

`Params`: `shadow_footway_r_m` (15.0), `shadow_footway_frac` (0.70),
`exclude_shadow_footways` (`true` — the app exposes a per-study switch in
step 3; `ss-cli run --no-shadow-footways` for now).
`CleaningSummary`: `shadow_footways_excluded_len_m`,
`shadow_footways_excluded_ways`.

## Tests (4 new, 58/58 total)

| test | proves |
|---|---|
| `f1g_shadow_footway_excluded_and_spur_reconnects` | a footway running the length of a street at constant 5 m offset is excluded; a real spur that only reached the network through it is welded back onto the street by 6b |
| `f1g_footway_crossing_at_right_angles_kept` | a footway merely CROSSING a street (near it for 30% of its own length, not 70%) is not its sidewalk |
| `f1g_footway_on_a_bridge_kept` | geometrically identical to the shadow case above, but `bridge=yes` — exempt outright |
| `f1g_footway_beside_pedestrian_street_kept` | only MOTOR streets can be shadowed; a footway beside a `highway=pedestrian` street is untouched |

## Gate

- `cargo test --release -p ss-core -p ss-ffi`: **58/58**, native and
  `--target x86_64-apple-darwin`.
- `flutter analyze`: no issues. `flutter test` ×3: **67 pass / 7 skip**,
  unchanged (no app code touched).
- `git diff main -- core/ss-core/src/analyze.rs`: **0 lines**.

### Vehicular byte-identity proof (`main` at `d1cd822`)

Same method as steps 1/1b: throwaway detached worktree, `singapore.json`,
vehicular, study-m 1200, radii 400/800, `cmp` on every output file.

| file | result |
|---|---|
| `results_vehicular.csv` / `.geojson` / `segments.dxf` / `summary_stats.csv` | **identical** |
| `manifest.json` | differs — **only** by 6 new fields (below) |
| `cleaning_log.csv` / `cleaning_marks.json` | differ — row order only (confirmed via structured JSON comparison, not raw `sort`, which does not mean anything on a single-blob JSON file) |

`manifest.json`'s only differences: `cleaning_summary.shadow_footways_
excluded_len_m` (0.0), `cleaning_summary.shadow_footways_excluded_ways`
(0), `parameters.exclude_shadow_footways` (true), `parameters.
shadow_footway_frac` (0.7), `parameters.shadow_footway_r_m` (15.0) — plus
the four fields step 1b already added, still present and unchanged. F1g's
own fields are correctly 0/inert for vehicular.

## Engine vs `tools/parallel-footway-audit.py`, per city

The brief's own requirement: agree within 2%. Both now apply the SAME
bridge/tunnel/layer exemptions (the audit script gained them for this
comparison — see below).

| city | engine | audit script | agreement |
|---|---|---|---|
| Venice | 1.930 km, 53 ways | 1.9 km, 53 ways | **exact** |
| Barcelona | 24.662 km, 1,353 ways | 24.8 km, 1,352 ways | **0.6%** |
| Tokyo | 31.750 km, 814 ways | 31.7 km, 814 ways | **0.2%** |
| Singapore | 2,778.475 km, 22,470 ways | 2,780.6 km, 22,403 ways | **0.08%** |

All four comfortably inside 2%. This did not hold on the first pass — see
below.

**`tools/parallel-footway-audit.py` was corrected to reach this.** Before
the level/bridge/tunnel exemption was added there too, the script (which
never had that exemption — it predates F1g) disagreed with the engine by
25.8% (Venice), 11.6% (Barcelona) and 22.6% (Tokyo). Chased down to Venice's
own bridges over its canals: 4.2 of the city's 44.6 km of candidate
footways are tagged `bridge=yes`, correctly exempt in the engine (a
footbridge is never a street's sidewalk) but not exempt in the script's
original, simpler geometry-only check. Once the script gained the same
`level_of()` and exemption the engine already had (`tools/parallel-
footway-audit.py`, this commit), agreement landed where the table above
shows it. This was a real, needed correction to the audit tool, not a
tuning of the engine to match a script that was itself measuring something
slightly different.

## The four-city matrix, F1g on vs off, at induce-r 3/6/12 (pedestrian)

Study-m 1200, radii 400/800. Vehicular row unaffected (F1g is pedestrian
branch only), shown once per city as the baseline.

### Venice

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 109 | 6,937 | 6,841 | 6,961 | 6,862 | 7,058 | 6,960 |
| shadow excluded | — | 0 | 1.93 km (53) | 0 | 1.93 km (53) | 0 | 1.93 km (53) |
| pieces kept/short/outside | 1/4/0 | 2/110/12 | 2/113/12 | 2/103/12 | 2/106/12 | 2/73/12 | 2/76/12 |
| junctions induced (orphan) | 2 (0) | 48 (11) | 49 (12) | 72 (11) | 73 (12) | 207 (11) | 207 (12) |

### Barcelona, Ciutat Vella

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 4,398 | 11,945 | 10,131 | 12,032 | 10,190 | 12,185 | 10,251 |
| shadow excluded | — | 0 | 24.66 km (1,353) | 0 | 24.66 km (1,353) | 0 | 24.66 km (1,353) |
| pieces kept/short/outside | 1/34/0 | 2/391/6 | 1/389/6 | 2/352/6 | 1/359/6 | 2/310/5 | 1/334/6 |
| junctions induced (orphan) | 19 (0) | 1,557 (1,498) | 807 (759) | 1,620 (1,491) | 854 (758) | 1,720 (1,487) | 921 (757) |

### Tokyo, Shibuya

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 13,593 | 18,701 | 17,076 | 18,739 | 17,125 | 18,834 | 17,198 |
| shadow excluded | — | 0 | 31.75 km (814) | 0 | 31.75 km (814) | 0 | 31.75 km (814) |
| pieces kept/short/outside | 1/22/0 | 2/195/2 | 3/231/2 | 2/184/2 | 4/220/2 | 1/169/2 | 3/206/2 |
| junctions induced (orphan) | 83 (0) | 511 (461) | 394 (358) | 545 (460) | 418 (357) | 653 (451) | 512 (354) |

### Singapore

| | vehicular | r=3 off | r=3 on | r=6 off | r=6 on | r=12 off | r=12 on |
|---|---|---|---|---|---|---|---|
| segments | 74,655 | 176,286 | 121,496 | 176,856 | 121,863 | 178,776 | 123,487 |
| shadow excluded | — | 0 | 2,778.48 km (22,470) | 0 | 2,778.48 km (22,470) | 0 | 2,778.48 km (22,470) |
| pieces kept/short/outside | 1/1,173/0 | 1/5,108/252 | 1/6,274/284 | 1/4,958/245 | 1/6,153/280 | 1/4,461/223 | 1/5,688/258 |
| junctions induced (orphan) | 329 (0) | 2,691 (2,015) | 6,154 (5,662) | 3,124 (2,013) | 6,440 (5,657) | 4,652 (2,012) | 7,579 (5,651) |

## Venice is NOT untouched — the brief's own assumption does not hold here

The brief's §8 said, in the same breath as proposing F1g: *"Venice is
untouched by construction (it has no motor streets to shadow)."* The
required test was to prove this: **Venice's segment count identical with
the rule on and off.** Measured directly, at every induce-r, it is not:

| | off | on | difference |
|---|---|---|---|
| network segments (r=3) | 6,937 | 6,841 | −96 |
| in-study segments (r=3) | 4,771 | 4,751 | −20 |

Venice's own audit table (step 0/1b, corrected) already showed 18 km of
`VEHICULAR`-class way in the 3 km fetch — not zero — plus a further ~9 km of
untyped/alley `service` ways, which F1g's own street-class definition (the
brief's own parenthetical: "the audit script's VEH set + untyped/alley
service") explicitly includes. 53 footways (1.93 km) run alongside enough
of that small network to be shadow-excluded, and the resulting reconnection
moves the segment count by a small but real and repeatable amount. This
is not a bug in the rule — the same test fixture
(`f1g_footway_on_a_bridge_kept`, `f1g_footway_beside_pedestrian_street_
kept`) proves the RULE only ever matches real motor streets, correctly —
it is the BRIEF's characterisation of Venice specifically that does not
hold once actually measured. Recorded rather than silently reconciled by
picking a narrower reading of "motor street" that was not asked for.

## What I did NOT do

Squares (S2/S3), app plumbing, the estimator factor, and the user guide are
steps 2–4, not started. `shadow_footway_r_m`/`_frac` (15 m / 70%) are the
brief's own numbers, not re-tuned.

## Anything I think is wrong, or worth a second look

- **Venice is not untouched by F1g**, contrary to the brief's own claim —
  see above. The effect is small (1.93 km, 53 ways, a double-digit segment
  count shift) but real and reproducible at every induce-r tested.
- The audit script needed a real correction (the level/bridge/tunnel
  exemption) to make the 2% comparison meaningful at all — without it the
  two were measuring subtly different things and disagreed by 12–26%. Worth
  the owner knowing this was a genuine tool defect fixed along the way, not
  a tolerance the engine was tuned to hit.
- Singapore's F1g effect is enormous in absolute terms (2,778 km, ~24% of
  the pedestrian network's total segments removed at r=3) — this is the
  direct, expected consequence of the parallel-footway-audit's own 63.9%
  finding from step 1b, now acted on rather than just measured. Worth a
  sanity look at the map before this ships, same as the welds.
