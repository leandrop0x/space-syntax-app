# Round 42 — step 1: INTERIM report (P33, motorway switch) — paused

**Paused at the owner's request** (the Mac's processors are needed): the code is
written and committed; the heavy runs and the full gate are NOT done. Nothing
below is a final result.

## Done (code)
- **Engine** (`core/`): `Params.exclude_motorways` (off by default; skipped in
  the manifest when off); `osm.rs` `is_motorway_like` + the vehicular check in
  `classify` (highway motorway / motorway_link, or `motorroad=yes`,
  `expressway=yes`, `toll=yes`; plain trunk stays; ignored for walkable);
  `Tags` gains `expressway` and `toll` (not serialised when absent); config key
  `exclude_motorways` in `ss-ffi` (vehicular only); `ss-cli --no-motorways`.
  Rust unit test `motorway_switch_rules`: each tag rule, trunk kept, off =
  unchanged, walkable ignores it. `cargo test --release`: 85 + 13 passed
  (before the pause).
- **App**: the switch on the pin screen ("Leave out motorways, expressways,
  tollways", vehicular only, off by default); `StudyParams`, `meta.json`
  (`exclude_motorways`, removed when off), re-run (`_paramsFromMeta`), Move
  pin, sync recipe, shared pin, Library card (list text + NO MOTORWAYS badge),
  route-tracing params, atlas footer (map pages and picture export),
  `REPRODUCE.txt` (note + `--no-motorways`). `flutter analyze`: no issues.
- **Test file** `test/motorway_switch_test.dart`: **20 tests pass**, run on
  its own (config, each tag rule end to end through the real engine including
  trunk-with-foot=no, plain trunk kept, walkable ignores it, re-run keeps it,
  sync/pin/Move pin, REPRODUCE, atlas, pin screen, Library card). (An earlier
  run used a stale engine library; and a tear-down that started an isolate hung
  the widget tests — fixed.)

## Done (measurements, before the pause) — owner's data
Published Manila cells (78 cells) and the Châtelet map (his region's 30
cells), vehicular, private roads in, ss-cli with and without `--no-motorways`:

| | segments off | on | removed |
|---|---|---|---|
| Metro Manila | 315,787 | 314,547 | 1,240 |
| Paris region | 132,340 | 131,059 | 1,281 |

By length of vehicular network (way geometry): **Manila 435.3 km of 23,379 km
(1.9%)** — motorway 313.8 km (all), motorway_link 111.4 (all), trunk 3.8 of
197.0, plus 6 km of toll/expressway-tagged tertiary/service. By name, out:
Skyway 70.9 km, North Luzon Expressway 54.9, South Luzon Expressway 44.8,
Manila–Cavite Expressway 25.1, Cavite–Laguna 20.3, NLEX–SLEX Connector 16.1,
NLEX Harbor Link 15.9, CAVITEX–C-5 Link 14.5, NAIA Expressway 10.1, Skyway
Extension 9.3. **In: EDSA (62.9 km, all trunk), C-5 (29.1 km; only its 14.5 km
CAVITEX–C-5 Link goes), Commonwealth, Roxas Boulevard.**
**Paris region 483.0 km of 10,519 km (4.6%)** — motorway 268.9, motorway_link
124.1, trunk 72.0 of 150.4 (those tagged motorroad=yes: N 118, parts of A86,
N 315…), trunk_link 17.2. Out: A86 (115 km incl. Duplex), A1 97, A15, Autoroute
du Nord, Autoroute de l'Est, A3, A4, N 118.

## The rule, as ruled (1 Oct): a trunk closed to BOTH walkers and cyclists

A `trunk` / `trunk_link` tagged **`foot=no` AND `bicycle=no`** counts as an
expressway and is left out, on top of `motorway` / `motorway_link`,
`motorroad=yes`, `expressway=yes`, `toll=yes`. (`Tags` gains `expressway`,
`toll`, `bicycle`, none serialised when absent.) Unit tests: both-closed trunk
and trunk_link out; `foot=no` alone, `bicycle=no` alone, `foot=no` with
`bicycle=yes`, `foot=yes` with `bicycle=no`, and a primary closed to both, all
stay. `cargo test --release`: 85 + 13 passed. App: a trunk closed to both is
left out end to end; a trunk closed to walkers only is kept.

**Tag scan (no engine run; km of way geometry), by rule:**

| | network | motorway rule only | + trunk closed to both | the extension adds |
|---|---|---|---|---|
| Metro Manila | 23,379 km | 435.3 km (1.9%) | 443.6 km (1.9%) | **8.3 km**, 42 ways |
| Châtelet map | 10,519 km | 483.0 km (4.6%) | see architect's scan: keeps the whole Périphérique out (71.5 km) | |

(The architect's scan gives Manila 8.4 km; mine 8.29 km in 42 ways — the same
within way-geometry rounding.)

## EDSA, Roxas and the rest: flyovers or gaps? (piece by piece)

For each connected run the narrowed rule removes, I checked (a) which kept
ways touch it (does the street continue connected) and (b) whether a **kept
ground-level road lies within 40 m along it**. Every run has a kept road in
parallel, so none is a gap in the street itself:

| run (lat, lon) | km | ways | what it is | kept road alongside |
|---|---|---|---|---|
| EDSA at Ortigas (14.5906, 121.0577) | 1.75 | 6 (2 bridge, 4 ground; trunk + trunk_link) | the Ortigas flyover and its ramps | EDSA trunk and trunk_link kept, touching both ends; 100% covered |
| EDSA at Ortigas north (14.5965, 121.0594) | 1.70 | 7 (2 bridge, 5 ground) | the same interchange, other side | EDSA [trunk] kept; 100% covered |
| EDSA at Monumento (14.6573, 120.9999) | 0.21 | 3 (1 bridge, 2 ground) | flyover ramps | EDSA [trunk] kept; 100% |
| Roxas Boulevard (14.5505, 120.9899) | 1.15 | 4 (3 ground, 1 bridge, trunk) | an underpass/flyover section at the Dapitan end | Roxas Boulevard [primary] and [trunk] kept at both ends; 100% covered |
| Roxas Boulevard (14.5497, 120.9902) | 0.56 | 3 (2 ground, 1 bridge) | the same | Roxas Boulevard [primary] kept; 100% |
| Guiguinto Overpass (14.8428, 120.8987) and (14.8439, 120.8981) | 0.77 + 0.76 | 5 + 5 | an expressway overpass and its ramps | Plaridel Bypass Road [trunk] and a trunk_link kept; 71–83% covered by kept roads within 40 m |
| Zapote Overpass (14.4677, 120.9668) and (14.4678, 120.9664) | 0.41 + 0.40 | 3 + 3 | overpass over the Coastal Line Road | Coastal Line Road [trunk] kept; 100% |

The rest (about 0.6 km) are small pieces of other roads. **Reading:** these
are grade-separated pieces (bridges and their ground ramps) of roads whose
through carriageways stay in the network, so the roads remain connected and
EDSA/Roxas are not cut; what goes is the flyover/ramp layer the owner meant.
The "ground" ways in these runs are the ramp pieces tagged with the same
closed-to-both access. (A visual check on the map has not been made.)

## Measured (before the second pause)

**Segment counts, switch on, new rule** (ss-cli, study 1,200 m, private roads
in): **Metro Manila 315,787 → 314,517 (−1,270)**; **Châtelet map 132,340 →
130,680 (−1,660)**.

**Proof with the switch off, against a fresh `main` build of `ss-cli`:**
`vehicular_proof.sh` IDENTICAL for Singapore and Barcelona (with relations),
sorted logs equal; and all files **including the manifest** identical for
Singapore and Barcelona vehicular and Venice and Barcelona walkable. **Gate:**
`cargo test --release` 85 + 13; `flutter analyze` clean; **app suite three
times: 285 passed, 7 skipped.**

## The Châtelet NAIN Rn top 1%, before and after (architect's computation, 2 Oct)

From the two finished runs (Châtelet region map, vehicular, private roads in,
10 km study, NAIN Rn, in-study top 1%): **switch off — 59% of the top 1% are
motorway/trunk classes** (54% by the rule) against 1% of the network, the
Périphérique alone 160 of 720; **switch on — 0%**, the top 1% led by Boulevard
Ney and the other Boulevards des Maréchaux, the Seine quays and Clichy. Mean
NAIN Rn of the top 1%: 1.97 → 1.15. With the motorways out, Rn's highest
streets are the next ring in, not the historic core.

## Heavy work (now done)
The Paris Rn "on" run finished; its numbers are above. Nothing remains.

Known limits: the pin screen's size estimate does not know about the switch (a
slight over-estimate); the cleaning report does not name the left-out
motorways; the "flyover, not gap" reading is from tags and geometry, not from
looking at the map.
