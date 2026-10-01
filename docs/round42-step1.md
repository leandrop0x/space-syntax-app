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
- **Test file** `test/motorway_switch_test.dart` written (config, each tag rule
  end to end through the real engine, trunk kept, walkable ignores it, re-run
  keeps it, sync/pin/Move pin, REPRODUCE, atlas, pin screen, Library card).
  **Not yet passed**: its first run used a stale `libss_ffi.dylib` (rebuilt
  since); the re-run was stopped by the pause.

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

**Finding for the owner — the Boulevard Périphérique STAYS.** In OpenStreetMap
it is `highway=trunk` without `motorroad=yes` (71.9 km kept, 0 out). By the
brief's rule (plain trunk stays) the switch therefore removes the A86, A3,
the northern and eastern autoroutes, but **not the Périphérique** — the road
that dominated his NAIN-Rn top 1%. Changing that is a rule change (e.g. also
drop trunks with `lanes` ≥ 3 and `maxspeed` ≥ 70, or name it) and is his
call; I did not change the rule.

## Proof so far
With the switch off, vs a fresh `main` build of `ss-cli`: Singapore and
Barcelona (with relations) vehicular, and Venice and Barcelona walkable —
**every file identical** (results, GeoJSON, DXF, summary, manifest) and sorted
cleaning logs equal; `vehicular_proof.sh` (REF= fresh main): IDENTICAL.

## Heavy work that remains (paused)
1. **Paris Rn runs** (study 10,000 m, R2000 + Rn, region map, switch off/on):
   pids 90573 / 90574, paused by the architect (SIGSTOP), ~60 CPU-minutes each
   so far, outputs `scratchpad/runs/paris_rn_{off,on}`. Needed for "Châtelet
   NAIN Rn top 1% before and after". Not killed.
2. `flutter test test/motorway_switch_test.dart` (one small file) to green.
3. The full app suite three times, and `cargo test` once more after the pause.
4. Final report numbers (top-1% by class before/after) and this document's
   completion.

Known limits: the pin screen's size estimate does not yet know about the
switch (it over-estimates slightly); the cleaning report does not name the
left-out motorways.
