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

## The rule, extended on the owner's ruling (1 Oct)

A `trunk` or `trunk_link` tagged **`foot=no`** now also counts as an expressway
and is left out — the test the walkable network already uses (osm.rs fix 2).
`classify` unchanged otherwise; `is_motorway_like` gains the one clause; unit
tests: trunk/trunk_link with `foot=no` out; trunk with `foot=yes` or
`designated`, and a *primary* with `foot=no`, stay. `cargo test --release -p
ss-core`: 85 passed (run once).

**Tag scan, no engine run** (the extracts' own tags; km of way geometry):

| | network | old rule | extended rule | the extension adds |
|---|---|---|---|---|
| Metro Manila | 23,379 km | 435.3 km (1.9%) | 463.7 km (2.0%) | **28.5 km**, 258 ways |
| Châtelet map | 10,519 km | 483.0 km (4.6%) | 595.1 km (5.7%) | **112.1 km**, 720 ways |

**Châtelet — what it adds:** Boulevard Périphérique Intérieur 35.8 km (180
ways) and Extérieur 35.7 km (170 ways) — the ring is now out — plus 36.9 km of
unnamed `trunk_link` (343 ways: the Périphérique's slip roads and similar),
and a few short limited-access pieces (Tunnel de Neuilly 0.9 km, N 13, Voie
AD/15, Avenue du Maréchal Foch 0.4, Avenue de Versailles 0.3, Pont de Neuilly).

**Metro Manila — for the owner to judge. The extension also takes city
avenues:** **EDSA 15.2 km** (112 ways: 102 trunk + 10 trunk_link; 81 on the
ground, 17 on bridges, 14 in tunnels) of EDSA's 62.9 km; **Roxas Boulevard
2.15 km** (23 ways, 21 on the ground); the Guiguinto and Zapote Overpasses
(2.4 km), 6.9 km of unnamed trunk_link, and small pieces of MacArthur Highway,
Aguinaldo Highway (0.25), Monumento Circle (0.25), Samson Road, National Road,
UN Avenue. So `foot=no` is **not only flyovers and underpasses on EDSA: 81 of
its 112 caught ways are at ground level** — in OpenStreetMap those are
carriageway pieces mapped with `foot=no` (walkers use the parallel
sidewalk/busway). With the switch on, EDSA would have gaps rather than being
whole (47.7 km of 62.9 km kept). If he wants EDSA whole, the rule can be
narrowed (e.g. only `foot=no` trunks that are also `motorroad`, `bridge`,
`tunnel`, or `maxspeed` ≥ 80); that is his call, I did not change it.

## Proof so far (taken before the rule extension — the extension only acts
## when the switch is on, but it is to be re-run)
With the switch off, vs a fresh `main` build of `ss-cli`: Singapore and
Barcelona (with relations) vehicular, and Venice and Barcelona walkable —
**every file identical** (results, GeoJSON, DXF, summary, manifest) and sorted
cleaning logs equal; `vehicular_proof.sh` (REF= fresh main): IDENTICAL.

## Heavy work that remains (paused)
1. **Paris Rn runs** (study 10,000 m, R2000 + Rn, region map): the "off" run
   (pid 90574) stays valid and is paused, not killed; the **"on" run (pid
   90573) was started under the OLD rule and must be redone** under the new
   one. Needed for "Châtelet NAIN Rn top 1% before and after".
2. The byte-identity re-proof (`vehicular_proof.sh` with `REF=` a fresh main
   build, plus walkable), the full `cargo test`, the full app suite three times.
3. The final report numbers (top 1% by class before/after, segments before and
   after under the extended rule — the table above is the old rule's) and this
   document's completion. Also re-measure the segment counts on Manila and
   the Châtelet map with `--no-motorways` under the new rule.

Known limits: the pin screen's size estimate does not yet know about the
switch (it over-estimates slightly); the cleaning report does not name the
left-out motorways.
