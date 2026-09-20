# The walkable network — architecture and audit, 20 September 2026

**Written for the coding session that implements it.** Read `docs/HANDOFF.md`
§0a and `docs/ux-round-2026-09-18.md` §7 (the rules) first. Punchlist P21.
Target: **build 40**, not 39. No build is cut without a change summary and the
owner's approval.

Owner, 20 Sep, after testing Barcelona's core, Venice and Tokyo: *"a lot of the
finer grain streets and pedestrian lanes/paths have disappeared - not
downloaded at all … can we have an option during network download to tick
whether to include these or not - i think a large part of the spatial
narrative is lost without these."*

---

## 1. What the code does today (audited)

- **They are downloaded.** Both Overpass queries are `way[highway]`
  (`app/lib/overpass.dart:55`, `:148`) — every street, lane, path and stair.
  The pre-built Philippine cells keep every highway way too
  (`ss-extracts/build_cells.py:50`). **Nothing needs re-downloading**, for any
  region or study already on a device — with one exception found later the
  same day: squares mapped as relations never arrive (§2, S3); they get a
  small top-up, not a re-download.
- **The engine throws them away on purpose**, at its first step:
  `core/ss-core/src/osm.rs` `classify()` keeps the vehicular list (`INCLUDE`,
  line 5) — no `pedestrian`, `footway`, `path`, `steps`, `track`. A
  pedestrianised street tagged `residential` + `motor_vehicle=no` is dropped
  too, counted as *private* (`is_private`, line 32) — the Ciutat Vella case.
- **A pedestrian network already exists in the engine and the app never asks
  for it.** `GraphVariant::Pedestrian` (`model.rs:~194`, spec v1.1):
  `INCLUDE_PED` (`osm.rs:13`), twins kept, slip-road removal skipped, tested
  (`lib.rs` `pedestrian_variant_selection_and_twins`). The FFI reads
  `"graph_variant": "pedestrian"` (`ss-ffi/src/lib.rs:118`) and writes
  `variant` into every payload header (`:219`, `:1204`, `:1287`). The app's
  `cfgJson` (`app/lib/pipeline.dart:88`) never sends it, and
  `results_screen.dart:1153` and `:2027` print the words "vehicular graph"
  unconditionally.
- **A study's folder is its pin**: `studyIdFor` = `lat_lon` to 4 places
  (`study_store.dart:24`). A walkable study and a vehicular study of the same
  pin would overwrite each other.

**Measured** on the map the app fetched for Singapore this morning (20 km
fetch, 267,203 ways; `extract.json` in the Mac container; script: count km by
tag from the raw file, which still carries every tag):

| | km | |
|---|---|---|
| Vehicular network today | 8,364 | |
| Independent footways, paths, tracks, steps, pedestrian streets | 5,119 | **+61%, downloaded and discarded** |
| Shared paths tagged `cycleway` + `foot=designated/yes` | 820 | park connectors — not in `INCLUDE_PED` at all |
| Sidewalks and crossings mapped as their own lines | 598 | duplicates of a street already in the network |
| Trunk roads with no `foot` tag | 276 | today's pedestrian rule would DROP these |
| Pedestrian squares mapped as areas | 69 (313 squares) | dropped in both modes |
| Streets called "private" only because `motor_vehicle=no/private` | 32 | |
| Indoor corridors / `indoor=yes` | 37 | |

## 2. Decision

**Two networks, chosen per study on the pin screen — not a tick that adds
lanes to the vehicular one.** *Streets for vehicles* (today's, the default) and
*Everything walkable*. A combined network describes neither movement: cars
cannot use a calle and nobody walks a motorway, so its choice values would
belong to no one. Space syntax practice keeps the two models apart; the engine
already does. (If the owner wants a third, combined mode, it is one more list
in `osm.rs` — his call, not assumed here.)

The existing pedestrian profile is not yet fit for the three cities he named.
Six selection fixes, **all in the pedestrian branch only**:

1. **Sidewalks and crossings out.** `footway` ∈ {`sidewalk`, `crossing`,
   `traffic_island`, `access_aisle`, `link`} duplicates a centreline that is
   already there; three parallel lines for one street split its through-movement
   three ways and reward the best-mapped district, not the best-connected one.
   Needs the `footway` tag kept by the loader (`model.rs` `Tags`, 13 → 16 tags
   with `indoor` and `motorroad`). Report the km excluded in the cleaning summary.
   *Known limit, say it in the guide:* sidewalks drawn as plain `footway` with
   no subtype cannot be told from real paths by tag. Do not geometry-match them
   in v1 (that is issue #9's twin-merge damage again); count "footway parallel
   to a kept street within 15 m for >70% of its length" and **show the number**.
2. **Trunk roads in unless `foot=no` or `motorroad=yes`.** Today: only with
   `foot=yes`, which would delete Aoyama-dori, EDSA and 276 km of Singapore.
   Motorways and their links never.
3. **`cycleway` in when `foot` ∈ {yes, designated, permissive}.** Untagged
   cycleways stay out (national defaults differ).
4. **"Private" is decided by `foot`, then `access` — never `motor_vehicle`** in
   this mode. `foot` ∈ {yes, designated, permissive} is public even under
   `access=private`; the *Include private roads* switch keeps its meaning.
5. **Indoors out in v1**: `indoor=yes`, `highway=corridor` (station and mall
   interiors — opening hours, stacked levels). Say so in the guide.
6. **Cleaning radii sized for lanes, not roads**: `induce_junction_r_m` 12 → 3,
   `snap_heal_r_m` 5 → 2 in this mode. Twelve metres was sized for a side
   street stopping short of a wide road; in Venice it welds a dead-end calle to
   the fondamenta across a 10 m canal — a bridge that does not exist.

**Squares are through spaces — owner's ruling, 20 Sep** (*"plazas and squares
should have their paths kept - trafalgar square appears as a void but in
reality it is an important through space"*). Not conditional on step 0.

*What the map holds* (audited in the London cell on the mini, 110 m around
Trafalgar Square): the vehicular network keeps 1,423 m of road around the
square and nothing else — the void he saw. Discarded with the rest: **17
`highway=pedestrian` lines named "Trafalgar Square" (684 m) and 49 footways
(950 m) that mappers drew ACROSS it, and 15 flights of steps** — 20 of them pass
within 45 m of the centre. Also there: 8 pedestrian area polygons, and 2,072 m
of separately drawn sidewalk against 1,423 m of street (fix 1 is not optional).
Asked of OpenStreetMap directly: Venice's historic centre has **586 squares
drawn as plain areas and 81 as multipolygon relations**; Barcelona's core 285
and 84; Shibuya–Shinjuku 289 and 102. **The relations are not downloaded** —
the query is `way[highway]`, and a relation's outer ring carries no highway tag.
They are the big squares with fountains and monuments in them.

Three rules, walkable network only (for cars a square IS a void, correctly):

- **S1 — keep every path drawn across a square.** The walkable selection
  already does; nothing to add. Trafalgar Square needs no invention at all.
- **S2 — where a square's entrances are not joined by drawn paths, join them.**
  `area=yes` is dropped before anything else today (`osm.rs:44`), so lanes that
  end on a campo's edge become dead ends and the largest-component rule deletes
  what they were holding. For each pedestrian area: an *entry* is a ring node
  shared with a kept line outside it; an *interior line* is a kept line with a
  node inside the polygon or running between two ring nodes. An entry touched
  by an interior line is served — leave it alone. Each unserved entry gets ONE
  synthetic segment: to the nearest node of the interior lines, or, when the
  square has no interior line at all, to the polygon's interior point
  (centroid, or the ring node nearest it when the centroid falls outside) — a
  star. Never a line where a mapped path already serves. Deterministic (entries
  sorted by node id), synthetic way id = −(area's id), logged as rule `R-AREA`,
  drawn distinctly in the cleanup stage, editable like any other segment. The
  builder streams ways in two passes — count the ring in pass 1, emit in pass 2.
  *The star is a modelling choice the owner may overrule (entrance-to-entrance
  sight lines are the alternative); ask before building the alternative, not
  before building this.*
- **S3 — download the squares that are relations.** Query becomes
  `(way[highway];relation[highway=pedestrian][type=multipolygon];);(._;>;);out body;`
  and the FETCH step flattens each relation's outer ring into a closed way
  tagged `highway=pedestrian`, `area=yes`, id = −(relation id), so the engine's
  extract format does not change. `ss-extracts/build_cells.py` likewise.
  Regions already on a device get a **top-up, not a re-download**: one small
  query per region for the relations alone, merged into its cells; the manifest
  records `squares: 1` so the app knows which regions have them, and the Regions
  card offers *Update squares*. A walkable study over a region without them
  says so on the pin screen rather than silently missing San Marco.

**Study identity.** Vehicular ids do not change (transfer, iCloud pins and
every study on every device stay valid). A walkable study's id is
`<lat>_<lon>_ped`. Six files build or parse ids (`move_pin`, `pipeline`,
`pin_screen`, `results_screen`, `study_store`, `transfer`) — audit each; check
what a device still on build ≤ 39 does when a `_ped` pin arrives by iCloud
(must ignore it, not crash, not file it as vehicular).

**App.** `StudyParams.graphVariant` follows `includePrivate` through all nine
files that carry it (`cloud_sync`, `move_pin`, `pipeline`, `rerun`,
`pin_screen`, `pipeline_screen`, `studies_screen`, `study_store`, `transfer`);
`meta.json` `graph_variant` (absent = vehicular). Pin screen: a two-way control
beside *Include private roads*, one sentence under it saying what each holds.
Library card badge *Walkable*. Results header, legend, atlas and sheet footers
read the payload's `variant` — the two hard-coded strings go. Re-run sheet gains
**Run as walkable network…** (same pin, radii, name + " (walkable)"; a sibling
study, the original untouched) — the way existing studies get their second
reading. Exports: `results_<variant>.csv/.geojson`, `REPRODUCE.txt` names the
variant, `ss-cli run --variant`. Estimator (`device_budget.dart:289`) takes a
per-variant factor from step 0 — a dense core may double its segments, and Rn
time goes with the square of that; the size verdict must say so before the run.

## 3. Done means

Venice, Barcelona's Ciutat Vella and a Tokyo ward each run as a walkable
study whose map shows the lanes, stairs and bridges; Trafalgar Square, a
Venetian campo and Plaça Reial read as through spaces, by their drawn paths
where mappers drew them; no
phantom canal crossings among the induced welds (owner eyeballs the 20
longest); the same pin holds both studies side by side; every screen, atlas
page and export says which network it is.

**Numbers are untouchable:** `analyze.rs` 0 lines; vehicular selection
byte-identical — prove it by running the OLD and NEW `ss-cli` on the Singapore
extract (vehicular, small radius) and `cmp` every output, plus the full gate.
New `osm.rs` tests, one per rule above; an area fixture (square, three entries);
app tests for the id suffix, coexistence at one pin, `meta` default, transfer.
One oracle-rig run on a dense walkable sample (very short segments, steps) to
confirm the depthmapX match holds on this kind of network.

## 4. Sequence

0. **Measure** (half a day, no app change): fetch Venice, Barcelona core, a
   Tokyo ward with `ss-cli fetch`; per city report km by class (the Singapore
   table), stranded km in pedestrian mode with and without the six fixes,
   induced welds at 12 m vs 3 m, segment count vs vehicular. Show the owner.
1. Engine selection + tags + tests (1 day). 2. Squares S2 + S3, with the
region top-up (2 days). 3. App plumbing, id suffix, re-run entry, tests (1.5 days).
4. Estimator factor, user guide ("Which network?"), punchlist, HANDOFF, PDFs
(half a day). Then a change summary for build 40.
