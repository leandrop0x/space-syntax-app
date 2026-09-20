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
   *Measured in step 0 (§5):* going from 12 m to 3 m removes 65–80% of the
   automatic welds. **Correction, same day:** `components_dropped` counts
   PIECES (`graph.rs:289` returns `ncomp - 1`), not edges — the step-0 report
   misread it and the architect's first review repeated it as "at most 0.7%
   more edges stranded". That figure is withdrawn. What is known: in Venice
   everything outside the main island group and the named islands is 9.9 km
   in ~110 crumbs (3.8% of 260 km) — the most that welding, 6b and S2 together
   are fighting over. 3 m stands as the default, and step 1 measures stranded
   KM at 3, 6 and 12 m so the choice rests on length, not on a count of pieces.
   **All of it was measured with sidewalks still in.**
   **6b — reconnect what fix 1 orphans.** A path that ended on a sidewalk or a
   crossing loses its only connection when that line is excluded, 4–12 m short
   of the street it served. The builder keeps the set of nodes that belonged to
   an excluded sidewalk/crossing/island way; a kept dead end on one of those
   nodes is welded by the EXISTING R5.2 code (same bearing guard, same level
   check) with a radius of 15 m instead of 3 — a per-node radius, no new
   geometry. Logged as `R5.2` with `detail` `sidewalk_orphan gap_m=…` so the
   cleanup map and the log tell the two kinds of weld apart.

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

## 5. Step 0 came back — reviewed by the architect, 20 Sep (branch `walkable`, `952fe4f`)

Full tables: `docs/walkable-step0-2026-09.md` on the branch. Every number below
was re-derived by the architect from the coder's own extracts and run outputs
and matched exactly. Pedestrian selection **as the engine stands today**, study
1,200 m, radii 400/800:

| city | in-study segments: vehicular → walkable | welds at 12 m → 3 m (walkable) | PIECES dropped at 12 m → 3 m | squares: areas / relations |
|---|---|---|---|---|
| Venice | 13 → 4,911 (378×) | 197 → 39 | 79 → 112 | 614 / 83 |
| Barcelona, Ciutat Vella | 953 → 7,088 (7.4×) | 417 → 148 | 125 → 162 | 483 / 136 |
| Tokyo, Shibuya | 2,061 → 5,266 (2.6×) | 361 → 94 | 77 → 97 | 189 / 17 |
| Singapore | 1,067 → 2,504 (2.3×) | 4,672 → 851 | 5,208 → 6,615 | 312 / 27 |

Venice is 190 km of `highway=pedestrian` lines, 48 km of footways and 1,135
flights of steps (the bridges) against 18 km a car can use — the vehicular
study of Venice describes a car park. **Added to step 1 by this review:**

- **6b above** (sidewalk orphans), and the four-city matrix re-run AFTER the
  six fixes — segments, welds by kind, stranded edges AND stranded length.
- `keep_largest_component()` (`graph.rs:289`) reports the LENGTH it drops
  (`components_dropped_length_m` in the cleaning summary), as every other rule
  already does — the coder's finding; the owner needs km, not an edge count.
- `export.rs:284` writes `"graph_variant": "vehicular"` whatever ran — the
  coder's finding. Take it from the params. (The vehicular byte-identity proof
  still holds: for a vehicular run the string is unchanged.)
- Known limit, for the guide: a sidewalk beside a road that is NOT in the
  walkable network (a motorway, a `foot=no` trunk) is dropped with the rest,
  although it is the only walkable line there. Count them in the matrix
  (sidewalk km within 25 m of an excluded road); decide from the number.

**Step 4's estimator cannot be one factor** — the ratio runs from 2.3× to 378×.
When the pin's map is already on disk (a region, or a cached extract), COUNT:
kept-way length in the fetch box ÷ the mean segment length the engine produces
(measure it in the step-1 matrix, per network). Only with no map on disk, fall
back to the vehicular guess × 3 and say plainly that a historic core can be far
more. The real count is known after Load either way; the verdict must refresh then.

## 6. Venice, all of it — owner, 20 Sep: *"shouldn't we drill down and really get all the fine grained parts of the network modeled"*

Measured by the architect on the coder's Venice extract (3 km fetch, walkable
selection with the six fixes, shared nodes only, before any welding): **260 km
of walkable line in 118 connected pieces.**

**Already complete once the walkable network exists** — nothing to build: 645
passages under buildings and covered ways (sotoporteghi, 7.4 km), 1,406 bridge
decks, 1,135 flights of steps, every dead-end calle (`stubs_trimmed` = 0 under
the conservative preset), and **560 of 614 squares are crossed by lines their
mappers drew** (S1).

**Still missing, in order of size:**

- **V1 — the islands. The engine deletes a quarter of Venice.** R5.4 keeps only
  the largest connected piece (`graph.rs:289`): 195 km stays; **65 km (25%) is
  deleted — Giudecca 21.6 km, Murano 18.4 + 5.5 km, San Giorgio Maggiore, the
  mainland edge, the Lido's tip.** No weld radius bridges the Giudecca canal, nor
  should it. In the walkable network, keep EVERY piece with at least 500 m of
  line; drop only the crumbs, and report pieces kept, pieces dropped and dropped
  km. Each piece is analysed within itself — on foot Giudecca IS a separate
  system, and depthmapX treats a disconnected segment map the same way.
  `analyze.rs` is not touched: a traversal reaches only its own piece already.
  Prove it: two disjoint grids analysed together == each analysed alone,
  bitwise, all measures. Legend, atlas footer and Library card say "N separate
  walkable areas". Vehicular R5.4 unchanged. **Step 1.**
  **Ferries stay out — owner's ruling, 20 Sep: *"they are not distinctly spatial
  affordances."*** The five gondola traghetti across the Grand Canal
  (`route=ferry`, named "Traghetto …"; 137 ferry ways within 3 km, the rest
  vaporetto lines) are services, not space: no switch, no download, in any
  city. The rule it sets for every later question of this kind: the walkable
  network is continuous public space a person can walk; whatever needs a
  vessel, a fare or a timetable is not part of it.
- **V2 — 54 small squares and courts with no drawn line** (50 compact — Campiello
  del Remer, Corte Barbaro, Campo Sant'Isepo…; 4 long and thin), 72 entrances.
  S2's join-to-centre is enough; no centreline extraction is needed — only 4
  street-shaped surfaces in all of central Venice lack a line.
- **V3 — the 83 squares stored as relations** (S3). Whether they hold drawn
  lines cannot be known until they are downloaded.
- Behind the existing *Include private roads* switch, as it should be: 15 km of
  private courts and gated calli.

## 7. Step 1 reviewed by the architect, 20 Sep (branch `walkable`, `0fef481`) — code accepted, measurements sent back

**Holds, verified independently:** gate green in the worktree after rebuilding
the engine library (53 engine tests natively and on the Intel slice, analyzer
clean, 67/7 three times); `analyze.rs` and `app/` 0 lines; the vehicular
network **byte-identical** — main's own `ss-cli` against the branch's on
`singapore.json`: results CSV, GeoJSON, DXF and summary identical, the manifest
gains five fields and changes none, and the two cleaning logs differ only in
row order — which they also do between two runs of main's own binary (sorted,
identical). The selection rules in `osm.rs` read as the brief wrote them. The
coder put the sidewalk-orphan set on `BuildStats`, not `Net`, after its first
attempt forced a one-line edit in `analyze.rs`'s test module (the watch caught
it; it corrected itself before committing).

**Does not hold — the three fetched cities were measured blind.**
`ss-cli fetch` reads Overpass into the engine's `Tags` struct and writes that
back, so `venice.json`, `barcelona.json` and `tokyo.json` carry **13 tag keys**;
the app-fetched `singapore.json` carries 444. `footway=`, `indoor=`,
`motorroad=`, `covered=` are simply not in those files. Fix 1, fix 5, 6b and
the motorroad rule therefore never ran in three of four cities, and the
report's conclusion that "European OSM mapping practice generally does not draw
sidewalks as separate ways" is an artefact of the fetch tool — the app-fetched
London cell has 2,072 m of `footway=sidewalk` around Trafalgar Square alone.
**The architect's step-0 acceptance missed it too**: the recount ran the audit
script on the same stripped files, so both sides agreed and both were blind.
Barcelona's 7.4× and Tokyo's 2.6× count drawn sidewalks as independent paths
and will fall. *The app is not affected — it stores Overpass's raw JSON.*

**Step 1b (then stop):**
1. `ss-cli fetch` writes every tag Overpass returns (the loader already skips
   what it does not read). Keep the old files as `*_13tags.json`, re-fetch the
   three cities, re-run `walkable-audit.py` and the matrix, correct both
   reports. `walkable-audit.py` warns when a file has ≤ 16 distinct tag keys.
   Read-only check: does `ss-extracts/build_cells.py` keep every tag?
2. **V1b — a kept piece must touch the study.** Measured on Singapore's 20 km
   fetch: of 280 walkable pieces of 500 m or more, **206 (2,658 km, 20%) lie
   wholly outside even a 10 km study circle** — Johor, Iskandar Puteri, Batam —
   and V1 as built keeps and analyses all of them. A piece with no segment
   inside the study circle cannot change any in-study number. Keep a piece only
   if it has ≥ 500 m of line AND at least one segment in the study area; report
   the rest as "outside the study" with their km. Test: in-study results
   bitwise equal with and without a far piece present.
3. The 1,694 km the vehicular rule drops in Singapore is **Johor (974 km — cut
   off because the border checkpoints are tagged private) and Batam**, other
   countries across the water. Record it; nothing to fix.
4. The "footway parallel to a kept street within 15 m for > 70% of its length"
   count — yes, now, as `tools/parallel-footway-audit.py` (not engine code): it
   is the number that says how many untagged sidewalks fix 1 cannot see.

## 8. Step 1b reviewed by the architect, 20 Sep (branch `walkable`, `b426dab`) — accepted

**The inputs first, this time:** the re-fetched files carry 171 (Venice), 354
(Barcelona) and 260 (Tokyo) distinct tag keys, with their `footway=` subtypes
(Barcelona 6,017 sidewalks and 4,781 crossings; Tokyo 1,471 and 1,367; Venice
44 and 33); the 13-tag files are kept beside them. Then: every figure in the
corrected reports recounted from the run outputs and matched; gate green in
the worktree (54 engine tests natively and on the Intel slice, analyzer clean,
67/7 three times); `analyze.rs` and `app/` 0 lines; vehicular output
byte-identical to main's on Singapore (results, GeoJSON, DXF, summary; sorted
cleaning log identical; manifest gains 7 fields, changes none).

| walkable, study 1,200 m, weld 3 m | in-study segments | drawn sidewalks + crossings excluded | paths reconnected (6b) | pieces kept / outside the study |
|---|---|---|---|---|
| Venice | 4,771 (vehicular: 13) | 3.7 km | 11 | 2 / 12 (59 km — Murano, the mainland, the Lido) |
| Barcelona, Ciutat Vella | 2,936 (953) | 521 km | 1,498 | 2 / 6 |
| Tokyo, Shibuya | 2,905 (2,061) | 211 km | 461 | 2 / 2 |
| Singapore | 2,091 (1,067) | 605 km | 2,015 | 1 / 252 (2,760 km — Johor, Batam) |

Barcelona's walkable count fell from 7,088 to 2,936 and Tokyo's from 5,266 to
2,905 once the rules could see the sidewalks: the first measurement had been
counting three lines per street. **V1b's consequence, to say in the guide:** an
island wholly outside the study circle is left out — it cannot change a study
number; a study large enough to reach it includes it.

**New finding — the sidewalks nobody tagged** (`tools/parallel-footway-audit.py`:
a kept footway with no subtype that runs within 15 m of a MOTOR street for more
than 70% of its own length):

| | km | share of the kept plain footways |
|---|---|---|
| Venice | 2.6 | 5.9% |
| Barcelona | 27.9 | 18.6% |
| Tokyo | 41.0 | 32.8% |
| Singapore | 2,887 | **63.9%** |

Where mappers draw sidewalks as plain footways — most of Asia — the tag rule
leaves the network tripled along most streets. "Count it and show the number"
(fix 1's known limit) is honest and not enough. **Proposed, owner to rule — F1g,
shadow footways:** in the walkable network a plain footway that shadows a motor
street by that same test IS that street's sidewalk, tagged or not — a street's
centreline stands for its whole space, pavements included. Excluded exactly as
fix 1 excludes tagged ones, with 6b reconnecting what hung off them. Exempt:
anything on a bridge or in a tunnel, steps, and ways with `layer` ≠ the
street's. Reported in km; on by default; a per-study switch turns it off. Venice
is untouched by construction (it has no motor streets to shadow). Would be
step 1c, before squares, with the same proofs.

## 9. Step 1c (F1g, shadow footways) reviewed by the architect, 20 Sep (branch `walkable`, `43fe7aa`) — accepted with one correction

Owner approved F1g the same day. **Holds:** gate green in the worktree (58
engine tests natively and on the Intel slice, analyzer clean, 67/7 three
times); `analyze.rs` and `app/` 0 lines; vehicular output byte-identical to
main's on Singapore. The rule lives in the builder (a pass that indexes motor
streets before footways are classified), not in `classify()`. **Corroborated
by the architect's own code** (a separate, cruder implementation with no level
matching — `shadow_check.py`, scratchpad): engine 1.9 / 24.7 / 31.8 / 2,778 km
for Venice / Barcelona / Tokyo / Singapore against 2.0 / 26.9 / 33.8 / 2,817.

**The brief was wrong about Venice and the coder was right to say so rather
than bend the rule:** the 3 km fetch holds Piazzale Roma and the Ponte della
Libertà — real motor streets — so F1g does fire there (1.9 km, 53 footways).

**The correction — the shadowed street must itself be IN the walkable
network.** The coder's first version required that, found it "undercounted"
against the audit script, and switched to a tag-class test (`is_motor_street`
= the vehicular class list). That makes a footway beside a motorway, a
`foot=no` trunk, or a bus-only road a "shadow" of a street that is not there
to stand for it: Piazzale Roma's roadways are `access=no`, so the walkable
network drops them — and the rule then drops their pavements too, leaving the
gateway to Venice a void; 6b cannot reconnect what hung off them because
there is no street to weld to. The justification for F1g is that a street's
centreline stands for its whole space; where there is no centreline, the
footway IS the space. Measured by the architect: 0.4 km of Venice's 2.0, 3.9 of
Barcelona's 26.9, 3.0 of Tokyo's 33.8 and 87 of Singapore's 2,817 km are
footways whose street is not in the network. **Step 1d:** index only motor-class
ways that the walkable selection keeps (`classify() == Include` under the
study's own `include_private_roads`); the audit script takes the same
definition; expect about 1.6 / 23.0 / 30.7 / 2,730 km. A test: a footway
beside an `access=no` road is KEPT, and beside the same road without the
restriction is excluded.

## 10. Step 1d accepted; the squares design reviewed — approved with changes (architect, 20 Sep, branch `walkable`, `894b7c1`)

**Step 1d holds:** the street index is now `classify() == Include &&
is_motor_street` (`graph.rs:350`); engine shadow lengths 1.6 / 22.5 / 30.0 /
2,697 km against the architect's independent 1.6 / 23.0 / 30.7 / 2,730; gate
green in the worktree (59 engine tests natively and on the Intel slice,
analyzer clean, 67/7 three times); `analyze.rs` and `app/` 0 lines; vehicular
output byte-identical to main's. With every rule on, in-study walkable
segments are Venice 4,763, Barcelona 2,546, Tokyo 2,541, Singapore 1,269.

**The design (`docs/walkable-step2-design-2026-09.md` on the branch) is sound
in shape. Six changes before any code:**

- **A — the id scheme is wrong arithmetic.** "−(the already-negative relation
  id) … stays negative" — it does not: −(−R) = +R, a positive number in real
  OSM way-id space; and a relation ring −R collides with the spokes of a
  way-square whose id happens to be R. Disjoint spaces, all negative: relation
  ring −(10¹² + R); spokes of way-square W −(2·10¹² + W); spokes of
  relation-square R −(3·10¹² + R). Shared across a square's spokes (the
  coder's question: yes, shared — "these belong to square X" is what a GIS
  user wants to select by); a test asserts no synthetic id is positive.
- **B — one spoke per touching line, not per ring node.** A street that runs
  along a square's side shares several consecutive ring nodes; a spoke from
  each is a fan of slivers into the centre, and slivers are angular noise.
  Group entry nodes by the kept way that makes them entries and by contiguity
  along the ring; keep ONE per group — the node nearest the target. Entries
  within 5 m of each other along the ring are one entry.
- **C — "interior" means inside.** A kept line between two ring nodes that
  runs ALONG the boundary is not interior. A line is interior only if the
  midpoint of at least one of its segments is strictly inside (≥ 0.5 m from
  the ring).
- **D — a spoke must stay in its square.** Sample it (quarter points); if any
  sample is outside the ring, try the next-nearest interior node (up to
  three), else skip and log `square_entry_unjoined`. Holes (fountains) are
  ignored in v1.
- **E — a better fallback than a ring node** (the brief's own rule, withdrawn):
  when the centroid is outside, take the midpoint of the widest inside
  interval of the horizontal line through the ring's bbox centre — strictly
  interior by construction. A ring node only as a last resort.
- **H — flatten relations ONCE, in the engine, not three times at fetch.** The
  design needs ring assembly in Rust (`ss-cli`), Dart (two call sites) and
  Python (`build_cells.py`) — three implementations of one algorithm. Instead
  the extract format gains an OPTIONAL `relations` array, raw as Overpass
  returns it; the app, `ss-cli fetch` and `build_cells.py` only change the
  query and carry relations (and their member ways) through, de-duplicated by
  id like ways; the engine's loader assembles rings in one place, with the
  tests. No geometry code in Dart or Python. The top-up appends raw relations
  and their members to cells the same way. (This supersedes the brief's
  "flatten at fetch".)

Also: a private square (`access=private`) follows *Include private roads* and
an indoor one follows fix 5; every new pass is pedestrian-only, so the
vehicular proof keeps holding; the step-2 report counts squares with ZERO
entries and squares that share an edge with another square (area-only streets
meeting area-only squares) — decide from the numbers whether adjacency needs a
rule. Tests added for A–E; the rest of the design's test list stands.

## 11. Step 2 (squares) reviewed by the architect, 20 Sep (branch `walkable`, `dbc271d`) — works on the owner's own case; four things sent back

**The owner's case, on his own downloaded London map** (region cell
`c5150_-15`, study 500 m on Trafalgar Square): vehicular — **0** segments
within 45 m of the square's centre, the void he saw; walkable — **15, every one
a path its mappers drew**, no synthetic spoke needed there. Elsewhere in that
cell 88 entrances were joined and 10 left unjoined.

**Holds, verified independently:** inputs carry relations (Venice 83, Barcelona
136, Tokyo 17) and full tags; engine 78 tests natively and on the Intel slice;
app suite 70/7 three times; `analyze.rs` and `pubspec.yaml` 0 lines; `app/`
touched only in `overpass.dart`, `regions.dart` and two tests; **the walkable
network is built identically on two runs of the same input** (Venice and
Barcelona: results, GeoJSON, DXF, manifest byte-identical — the coder skipped
its determinism test, so the architect ran one); vehicular output
byte-identical to main's on Singapore, and — new, because the app's query will
now put relation squares into EVERY study's map — on the new Barcelona file
too: main's own engine loads it and the results match byte for byte.

| walkable, all rules, study 1,200 m | squares found | entrances joined / unjoined | squares with no entrance | squares sharing an edge |
|---|---|---|---|---|
| Venice | 693 | 294 / 14 | 66 | 120 |
| Barcelona | 636 | 197 / 13 | **243** | 245 |
| Tokyo | 214 | 67 / 18 | 48 | 169 |
| Singapore (file has no relations; lacks 27) | 323 | 181 / 10 | 83 | 64 |

**Sent back (step 2b):**
1. **The gate claim was false: `flutter analyze` is not clean** — one warning,
   an unused variable in the coder's own new test (`test/regions_test.dart:136`).
2. **The relation pass leaks into vehicular studies.** Results are identical,
   but a VEHICULAR run on the Barcelona file gains five `R-AREA
   relation_square_unchainable` rows in its cleaning log (24 rows on main, 29
   on the branch). A square is a void for cars; a car study's log must not
   mention squares. The vehicular proof now runs on a file WITH relations too,
   sorted cleaning log included.
3. **No step-2 report was committed** ("sent above" is not the record), and four
   designed tests were skipped — determinism, the concave end-to-end case, the
   V1b interaction, the F1g/6b non-interaction. All four are wanted.
4. 5 of Barcelona's 136 relations and 1 of Venice's 83 are "unchainable". A
   valid multipolygon may have SEVERAL outer rings and members stored in
   either direction: emit one square per closed ring, reverse members as
   needed, and report what is still unchainable and why.

**Not yet a rule — measure first:** 243 of Barcelona's 636 squares have no
entrance and 245 share an edge with another square. Barcelona's mappers draw
pavements as surfaces, so most of these are probably kerbside slivers the
street's centreline already stands for — but a real plaza whose ring follows
the kerb shares no node with the streets around it either, and stays a void.
Step 2b characterises them (area, compactness, distance to the nearest kept
line, the 20 largest by name); the rule, if one is needed, is decided from that.

`ss-extracts/build_cells.py` is in the other (public) repo, not this one; the
pre-built Philippine cells get their squares through the app's top-up like any
region, so it can wait for its own approved task.

## 12. Step 2b reviewed by the architect, 20 Sep (branch `walkable`, `aa7f71e`) — accepted; the entrance-less plazas ARE voids, rule proposed

**Holds, verified independently:** `flutter analyze` — *No issues found* (my
run); engine 86 tests natively and on the Intel slice, app suite 70/7 three
times; `analyze.rs`, `pubspec.yaml` 0 lines; vehicular output byte-identical to
main's on BOTH files, sorted cleaning logs included (Barcelona 24 rows on each
side now); the walkable network still builds identically twice after the
chaining change; the report and the four skipped tests are committed; every
previously unchainable relation now yields its squares (Venice 1 → 0,
Barcelona 5 → 0).

**The measurement, and what the architect added to it.** The coder's census:
most entrance-less squares are small and within a few metres of a kept line,
as guessed — but 34 in Barcelona, 14 in Singapore, 2 in Tokyo and 1 in Venice
are ≥ 400 m², compact and within 10 m of a line. "No entrance" only means no
ring node is SHARED with a line; a square can still be carried by paths drawn
across it. So the architect counted walkable segments inside Barcelona's 20
largest: **Plaça de Catalunya is fine (32 drawn segments inside) — and 16 of
the 20 are true voids**: Pla de Palau, Plaça de Pau Vila, Plaça del Poeta
Boscà, Plaça de Joan Pelegrí, the pedestrian strips of Avinguda de la Reina
Maria Cristina and the Diagonal, the Moll de Barcelona. Their rings follow
the kerb, no path is drawn inside, and nothing shares a node with them. This
is the owner's Trafalgar Square complaint in its second form.

**Proposed, owner to rule — S4, a square nobody drew a way into.** Only for a
pedestrian area with NO shared-node entrance and NO interior line, of at least
200 m² (smaller ones are kerbside slivers the street's centreline stands for):

- **Compact (compactness ≤ 2.0): a star.** From the interior point, at most one
  spoke per 45° sector, toward the nearest kept line that comes within 10 m of
  the ring in that sector. Each spoke ends on the ring; its outer end is handed
  to the EXISTING R5.2 weld as a 15 m orphan (the mechanism 6b already uses),
  which splits the street and makes the junction. No new welding code.
- **Long and thin (compactness > 2.0): a spine.** One synthetic line along the
  principal axis, 5 m in from each end, kept only if it stays inside the ring
  (else treated as compact); its two ends, and the point of the spine nearest
  each side street that comes within 10 m, are joined the same way. A promenade
  is a line, not a star.
- Logged `R-AREA` `square_opened` with the mode; drawn distinctly; removable in
  the cleanup editor like any segment; reported per city (opened / left alone
  / too small). Squares that share an edge with another square get no rule:
  S4 joins a void to its streets directly, so adjacency no longer matters.

## 13. Step 2c (S4) reviewed by the architect, 20 Sep (branch `walkable`, `f118c74`) — the gate holds, the rule does not yet do its job

Owner approved S4 the same day. **Holds, verified independently:** engine 92
tests natively and on the Intel slice, analyzer clean (my run), app suite 70/7
three times; `analyze.rs`, `app/`, `pubspec.yaml` 0 lines this step; vehicular
output byte-identical to main's on both files, sorted cleaning logs included;
the walkable network still builds identically twice. The coder found and fixed
a real bug on the way (two of a square's own spoke tips welding to each other).

**On real data it opens a minority.** The engine logs 173 squares "opened" in
Barcelona (60 stars, 113 spines). Measured by OUTCOME — walkable segments whose
true midpoint lies inside the square, in the final network — of the 16 large
voids of §12: **4 are now through spaces** (Plaça del Poeta Boscà, Plaça de Pau
Vila, Pla de Palau, one unnamed), the coder's exact point-in-polygon count says
6, and **at least 10 remain voids.** (The architect's first recount said 16:
it took a segment's middle VERTEX for its midpoint, which for a two-point spoke
is its tip. Corrected before reporting.) Two causes, read from the engine's own
marks:

- **"Opened" is logged when the star is drawn, not when it connects.** The
  Diagonal strip (spine, 3 spokes), Plaça de Nemesi Ponsati (star 3), the Moll
  de Barcelona (star 1), a 16,844 m² and a 4,129 m² ring are all logged
  `square_opened` and hold no segment in the result: the tips found no weld, the
  star floated, and the 500 m piece rule threw it away as a crumb. The coder's
  own explanation for three of them — the interior point degenerating to a ring
  node on long thin shapes — means change E's scanline point is not used on
  S4's path.
- **"Has an interior line" is judged by presence, not by connection.** Avinguda
  de la Reina Maria Cristina, Plaça de Joan Pelegrí, the second Plaça de
  Catalunya ring and three unnamed squares (3,400–6,800 m²) were left alone as
  having an interior line — and hold no segment in the result. Their drawn paths
  stop at the kerb, share no node with anything, are not sidewalk orphans, and
  are dropped as crumbs. The path exists in the map and not in the network.

**Step 2d — judge squares by outcome:**
1. After welding and the piece filter, classify every square ≥ 200 m² as
   *through* (a kept segment's true midpoint is inside its ring, exact
   point-in-polygon) or *void*; the manifest carries `squares_through` and
   `squares_void`, and the report gives voids before and after per city. A rule
   that leaves a square void logs `square_open_failed` with the reason.
2. **A drawn path that stops at the kerb:** a dead end of a kept line lying
   within 2 m of a square's ring (inside or on it) is handed to the existing
   15 m orphan weld, exactly as 6b's are. Then S4 runs for squares STILL void.
3. S4's hub uses change E's interior point on every path; a spoke tip with no
   kept line within 15 m is not drawn; if fewer than two spokes connect, the
   square is reported, not faked.
4. Target on Barcelona's 16: at most 2 left void, each explained by name.

## 14. Step 2d reviewed by the architect, 20 Sep (branch `walkable`, `2949dab`) — accepted; the engine work is done

**Holds, verified independently:** engine 94 tests natively and on the Intel
slice, analyzer clean (my run), app suite 70/7 three times; `analyze.rs`,
`app/`, `pubspec.yaml` 0 lines this step; vehicular output byte-identical to
main's on both files with sorted cleaning logs; the walkable network builds
identically twice, manifest included.

**The coder's count was right and the architect's yardstick was wrong.** The
inner-circle proxy used in §12–§13 mis-reads long shapes (a spine's pieces have
their midpoints far from the centroid). Redone with exact point-in-polygon on
the real rings, in the architect's own code: before S4, **14** of Barcelona's
20 largest entrance-less squares were voids (not 16); after step 2d **8 are
through spaces** — Plaça del Poeta Boscà, Pla de Palau, Plaça de Pau Vila, the
3,797 m² Plaça de Catalunya ring, the Moll de Barcelona and three unnamed —
and **6 remain void**, exactly the coder's figures. It reported 8 of 14
against a target of "at most 2 void" rather than loosening a threshold to hit
the number. Barcelona overall: 477 squares through, 87 void, 47 too small.

**The six, by the engine's own `square_open_failed` reasons:** the Diagonal
strip and Plaça de Nemesi Ponsati drew and welded, but sit 3.1 and 2.7 km from
the pin — at the edge of the 3 km TEST download, where the streets they joined
are themselves cut-off crumbs; an artefact of the test extract, not of the
rule. Three (16,844 m² beside Plaça de Catalunya, 6,762 and 3,412 m²) hold a
drawn path that ends more than 2 m inside the kerb and is dropped as a crumb.
One (6,420 m²) has no kept line within reach. **Known limit, accepted for v1:**
a square the rule cannot open says so by name and reason in the cleaning log
and on the cleanup map, where the analyst can link it by hand; follow-up logged
(a drawn path stranded INSIDE a square should become the star's hub).

**Steps 0–2 are closed.** Next: step 3 (the app), then step 4 (estimator, user
guide, punchlist, HANDOFF, PDFs), then the change summary for build 40.

## 15. Step 3 (the app) reviewed by the architect, 20 Sep (branch `walkable`, `11f90d5`) — accepted; two small fixes ride with step 4

**Holds, verified independently:** only the allowed areas changed — 14 files
under `app/lib`, 4 new test files, and 6 lines of config parsing in `ss-ffi`;
`core/ss-core` 0 files since `2949dab`, `analyze.rs` 0 lines, `pubspec`, `ios/`,
`macos/`, `android/` and the build scripts 0 files; engine 94 tests natively and
on the Intel slice; analyzer clean (my run); app suite **89/7 three times**
(was 70/7) — coexistence of both networks at one pin, the `_ped` id round trip
including `split('_')`, transfer carrying the variant, and a walkable study
gaining a radius end to end through the real engine all pass. The vehicular
proof stands by construction: `ss-cli` depends only on `ss-core`, which did not
change. The pasted instruction reached the coder window exactly once (the owner
re-entered it; no duplicate, no other window touched).

**Two real bugs the coder found on the way, both pre-existing traps for this
feature:** *Recompute all* and *Add radii* rebuilt their parameters without the
network and would have silently turned a walkable study vehicular; and
importing a walkable bundle at a pin that already held a vehicular study would
have overwritten it. Both fixed, both tested.

**Older builds and iCloud — the coder's analysis is right, its conclusion too
pessimistic.** A `_ped` pin synced to a device on build ≤ 39 lands in its own
folder and harms nothing, but tapping it there starts a VEHICULAR run at that
pin (old code rebuilds the id from the coordinates) — and if a finished
vehicular study already sits there, re-runs over it. The coder says this needs
every device updated. It does not: both native sides pass Dart only keys with
the prefix `study:` (`ios/Runner/AppDelegate.swift:72`,
`macos/Runner/MainFlutterWindow.swift:70`). **Write walkable pins under
`studyw:`** — old builds never see them; the new build's two native filters
accept both prefixes. Two lines of Swift, the first native change of this work,
allowed for exactly that.

**Step 3b (with step 4):** the `studyw:` key space; wire Move pin and route
tracing on the results screen a *Run as…* sibling opens in. **Accepted limits
for v1:** the network label comes from `meta.json`, not the payload (the fast
results file's trailer does not carry it); sidewalk and shadow exclusions show
as kilometres in the cleaning sheet, not as marks on the map (the engine logs
no position for them — an `ss-core` follow-up).


## 16. Step 3b + step 4 reviewed by the architect, 20 Sep (branch `walkable`, `3be42cf`) — accepted; one thing back before the merge

**Holds, verified independently (not the coder's gate):** only allowed paths
changed — `app/lib`, `app/test`, the two permitted Swift files and docs;
`core/ss-core` **0 files** since `2949dab`, `analyze.rs` **0 lines** against
`main`, `pubspec.yaml` 0 lines; engine **94 tests natively and 94 on the Intel
slice**, `flutter analyze` clean (my run), app suite **101 passed / 7 skipped,
three runs of three** (was 89/7). Vehicular byte-identity **re-run by this seat
rather than inherited**: main's own pre-walkable `ss-cli` (built 18 Sep, before
any of this existed) against the branch's, on Singapore AND Barcelona-with-
relations — results CSV, GeoJSON, DXF and summary identical on both, sorted
cleaning logs identical hash for hash. Pedestrian **determinism**: Venice run
twice through the branch's `ss-cli`, results/GeoJSON/DXF/summary/manifest all
identical. Secrets: the old key password's VALUE occurs **0** times in the
branch's git objects (counted, never displayed).

**The two native lines are exactly what was allowed**, one functional line in
each file, and the prefix semantics are right: `"studyw:"` does NOT satisfy
`hasPrefix("study:")`, so a build ≤ 39 never reads a walkable pin. The Dart
side tests `studyw:` before `study:` and ignores a prefix it does not know
rather than guessing.

**The `dart format` disclosure is true, and checking it is the point.** The
coder reported that it accidentally reformatted the whole of
`results_screen.dart` — a 3,046-line diff for a small change — and flagged it
rather than letting it pass. Verified by normalising both revisions through the
same formatter and again ignoring indentation: the real change is **210 content
lines**, every one of them the described work (the sibling's own
`onMovePin`/`onPrepareRoute` built from its own `meta.json`, the re-run sheet
wrapped in a `SingleChildScrollView`, the action bar scrolling, the title `Row`
becoming a `Wrap`). Nothing numeric, nothing in the results path. The
disclosure was honest and the diff is what it says it is.

**Sent back as step 4b — the estimator under-predicts exactly the cities this
whole feature is for.** `device_budget.dart:429` divides kept metres by ONE
global constant, `_meanSegmentLenPedestrianM = 105.0`, taken as a mean across
the four measured cities weighted by network size — so Singapore, whose figure
is 119.5 m/segment, sets it. The coder's own per-city table gives **Venice
39.0, Barcelona 61.4, Tokyo 53.1**. The estimate is therefore **1.7× to 2.7×
too FEW segments** in every dense core, and the pre-run cost of Rn goes with
the square of the count, so the work is understated by roughly 3–7×. Measured
against the real thing: this seat's own Venice pedestrian run builds **7,009
segments**, where 105 m/segment over the same map implies about 2,600 — and
§6's independently measured 260 km of Venice walkable line says the same. Worse,
this is the `fromMap: true` path, presented to the analyst as a real count from
his own map with **no caveat attached** (the caveat string is only set on the
no-map guess), and it feeds the ok / tight / too-big verdict directly
(`pin_screen.dart:199`). Brief §5 asked for this estimator precisely so a
historic core could not be started blind; a confident number that is optimistic
by 2.7× on Venice is worse than the honest guess it replaced.

*The fix, and it is small.* Do not use a constant at all on the map path: the
estimator already parses every node and way to sum kept length, so in the same
pass count how many ways use each node and split each kept way at its shared
nodes — the count of junction-to-junction pieces IS what the engine produces
(its own Venice log records 3,014 segments that are "not straight", i.e. it
keeps polylines and does not split at bends, so the two definitions agree).
Keep a constant only for the no-map fallback, and make it the most conservative
measured figure (39 m/segment), never the mean: this estimate's failure is
asymmetric — too big only wastes a warning, too small starts a run that cannot
finish. Carry a short caveat on the map path too.

**Three smaller things, with it:** the ship-gate list in
`docs/build-40-change-summary.md` ticks vehicular byte-identity `[x]` although
the report says plainly it was not re-run this stop and holds "by
construction" — it is in fact true (this seat re-ran it), but a ticked box must
mean measured, which is the whole reason the gate exists; `docs/HANDOFF.md`,
`docs/punchlist.md` and the change summary are dated **2026-09-21** when the
work was done on the 20th at 22:5x; and the committed `results_screen.dart` is
still not `dart format`-clean (the formatter changes it again), so the next
person will get another noisy diff.

**The change summary also has to grow, and that is not the coder's fault.**
The owner ruled after this step was sent that there will be **no build 39** —
everything consolidates into build 40. Every post-38 commit on `main` is already
an ancestor of `walkable`, so nothing more has to be merged, but the only
user-visible app change among them, **M1's live ETA** (`740c841`,
`device_budget.dart` + `pipeline.dart`), is not in the summary and must be.

## 17. Step 4b, and the FINAL review of the whole `walkable` branch (architect, 20 Sep, `e86daf3`)

**Step 4b did what was asked, and the estimator was tested by outcome, not by
its own account.** `keptWayStats` now counts real junction-to-junction segments
in the pass that already sums kept length: a node splits the ways through it
wherever its raw sub-edge DEGREE, summed over every kept way, is anything but
2 — which correctly refuses to treat one street drawn as several way objects
meeting end to end as a junction. The coder's first version split at any node
two way OBJECTS referenced, ran 50–140% high, and was caught by a test it wrote
for that exact case before it shipped.

**Measured by this seat**, running the coder's own Dart function over the four
real extracts and comparing against what the engine actually builds
(`ss-cli … --variant pedestrian`, whole-extract `network:` count):

| | estimator | engine | error | the old constant would have said |
|---|---|---|---|---|
| Venice | 8,751 | 7,009 | **+25%** | 2,505 — **2.8× too few** |
| Barcelona | 11,574 | 11,027 | **+5%** | |
| Tokyo | 18,708 | 17,351 | **+8%** | |
| Singapore | 215,358 | 122,745 | **+76%** | |

Every city now errs HIGH — the safe direction, since an over-warning costs a
shrug and an under-warning costs a run that cannot finish. Venice's kept length
comes out at 263 km against the 260 km measured independently in §6, which is
the check that the length half is right too. Singapore's +76% is Singapore's own
duplicate-heavy mapping, which the engine's dedup and stub trimming remove and
this figure does not replicate; the coder reported it plainly rather than
loosening a tolerance, and both paths now carry their own caveat text (the
`_diskSegments == null` guard that had hidden the caveat on the map path is
gone). **The three record fixes are done**: the ship-gate box now says the
vehicular proof was freshly re-measured (it was — re-run again here at
`e86daf3`, still identical on both cities), the 21 September dates are corrected
throughout, and the change summary carries M1's live ETA and the no-build-39
sweep including the `1.0.0+38 → 1.0.0+40` line.

**One instruction the coder did NOT follow, and was right not to.** It was told
to make the no-map fallback use the most conservative measured figure, 39
m/segment. It reported back that the fallback estimates by AREA DENSITY, not by
length, so converting needs a pedestrian/vehicular kept-km ratio nobody has
measured — and left the existing density×3 alone rather than invent one. That
is the correct call and the right way to push back. *One correction to its
reasoning for the record:* its claim that ×3 "sits above every usable measured
ratio" holds for Barcelona (2.67×), Tokyo (1.23×) and Singapore (1.19×) but not
for Venice, whose vehicular network is 13 segments — ×3 is nowhere near it. The
no-map path is therefore still weak in a historic core; it is a pre-fetch guess,
it says so in its caveat, and the real count replaces it after Load. Accepted
for v1, logged here rather than left implicit.

### The final review — the whole branch against `main`

- **Scope:** 67 files. Engine (`osm`, `graph`, `clean`, `geo`, `squares`,
  `model`, `export`, `lib`), `ss-cli`, `ss-ffi`, the app, 8 new test files,
  docs and two audit scripts.
- **`analyze.rs`: not touched by a single commit on the branch**, not merely
  zero in the final diff — checked with `git log main..origin/walkable --
  analyze.rs`, empty. Every stored number is computed by the same code as
  build 38.
- **Vehicular output byte-identical** to a `ss-cli` built from `main` on 18
  September, before any of this existed — Singapore and Barcelona-with-
  relations, results/GeoJSON/DXF/summary identical, sorted cleaning logs
  identical hash for hash. Re-run at this tip.
- **Nine exported FFI symbols on both sides** (`main` 9, branch 9), so the
  existing ship gate's symbol count still applies unchanged.
- **`pubspec.yaml`, `android/`, `tools/build-*` untouched**; `ios/` and
  `macos/` changed by exactly one functional line each.
- **Gate at `e86daf3`:** 94 engine tests natively and 94 on the Intel slice
  under Rosetta, `flutter analyze` clean, app suite 106 passed / 7 skipped,
  three runs of three. Pedestrian determinism verified at `3be42cf` and still
  standing — `core/` did not change in step 4b.
- **It merges into `main` with no conflicts** (`git merge-tree --write-tree`,
  clean; nothing in either tree was touched to find out).
- **Every ticked box in `docs/build-40-change-summary.md` was independently
  re-measured here**, and the open boxes are the right ones: merge, rebuild the
  engine libraries, bump to `1.0.0+40`, a real device build, click-through on
  both networks, and the owner's go-ahead.

**Verdict: the branch is ready to merge, and the change summary is an honest
account of it.** Both decisions are the owner's. Nothing is built, installed,
uploaded or published until he approves the summary.
