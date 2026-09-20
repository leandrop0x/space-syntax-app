# Walkable network — step 2 design: squares (S1–S3, V2, V3), 20 September 2026

Punchlist P21. Design only, per the owner's instruction — **no code in this
document or this stop**. Covers `docs/pedestrian-network-2026-09-20.md` §2's
S1–S3 and §6's V2/V3: keeping every drawn path across a square (S1, already
done — nothing to design), joining a square's unserved entrances (S2),
downloading squares stored as relations (S3), and the two Venice-specific
consequences of S2/S3 (V2, V3). Written so the next stop can implement
directly from it; every open modelling choice is called out rather than
silently decided here.

---

## 1. What "square" means for this design

A **pedestrian area**: a way with `area=yes` and a pedestrian-walkable
highway class (`pedestrian`, or a `footway`/`path` drawn as a closed
polygon — the same class test `classify()` already applies to a normal
line, minus the line-only checks that don't apply to a ring). Today
`osm.rs`'s `classify()` drops every `area=yes` way at line 73, before
even reading its highway tag — the very first check in the function, ahead
of fix 5's indoor check. S1/S2 need these ways, so this is the one place
`classify()` itself changes for step 2: `area=yes` pedestrian ways stop
being an unconditional `ExcludedOther` and become a new `Selection::Area`
(pedestrian branch only — vehicular's early return is untouched, a square
is correctly a void for cars), carrying the way's ring intact instead of
being thrown away at word one.

A square's ring is closed (`way.nodes.first() == way.nodes.last()`) by
construction for a directly-mapped `area=yes` way, and by construction (see
§3) for a flattened relation square too — S3's flattening always produces a
closed way. An area whose nodes do not close (a mapping error) is out of
scope for S1/S2: logged and skipped, not guessed at.

---

## 2. S1 — every drawn path across a square: nothing to design

Already true today, mechanically: fix 1–6b's pedestrian selection keeps
`footway`/`path`/`pedestrian`/`steps` lines regardless of whether they
happen to cross a polygon nobody is building yet. The moment S2 stops
throwing the polygon away, every line a mapper drew across a campo is
already in the graph, sharing nodes with the ring exactly where it
physically does. S1 is a consequence of S2 existing, not a rule of its own
— the brief says as much ("nothing to add").

---

## 3. S2 — joining unserved entrances

### 3.1 Entries and interior lines, precisely

For one pedestrian area (ring nodes `R = [r0, r1, …, rn-1, r0]`):

- **Entry**: a ring node `ri` that is also a node of some kept line OUTSIDE
  the polygon — "outside" meaning the line is not itself part of this ring
  (a square's own boundary way never counts as its own entry-server) and is
  a normal `Selection::Include` edge, per the existing pedestrian selection.
  An entry is a point where a real street or path physically touches the
  square's edge, whether or not it continues INTO the square.
- **Interior line**: a kept line with either (a) a node strictly inside the
  polygon (point-in-polygon, §3.2), or (b) both its endpoints on two
  *different* ring nodes, running between them (a mapped through-path like
  Trafalgar Square's 49 crossing footways — S1's case, now visible to S2
  because the ring exists). A line touching only ONE ring node and going
  nowhere else near the polygon is not interior on its own; it is exactly
  what makes that node an entry.
- **Served entry**: an entry `ri` where some interior line ALSO touches
  `ri` (shares that node, or the interior line's own path passes through
  it). Left alone — nothing to add, S1 already carries it.
- **Unserved entry**: an entry with no interior line touching it. Gets
  exactly one synthetic segment (§3.3).

An entry that is not touched by ANY line at all — a ring node that exists
purely as polygon geometry, never shared with a street — is not an entry
by this definition (nothing to be "served" or "unserved" about) and is
correctly ignored: it contributes no reason to add a segment there. This
matters for V2's compact squares, where most of the ring never touches a
street at all; only the handful of nodes that do are candidate entries.

### 3.2 Point-in-polygon and the interior point

Two small, self-contained geometry primitives, new to `geo.rs` (no
existing point-in-polygon or centroid helper today — checked directly):

- **Point-in-polygon**: standard ray casting (odd-even rule) over the
  ring's projected `Vec<Pt>`, O(ring length) per query. A square's ring is
  small (tens of nodes, not thousands), and this only ever runs once per
  candidate node per square, not in a hot loop — no spatial index needed,
  unlike the 15 m/70 m grids fix 6b and F1g already use for a much larger
  candidate set.
- **Interior point**: the ring's centroid (simple polygon centroid formula,
  not the vertex average — a concave campo's vertex average can sit outside
  its own outline). If the centroid itself fails the point-in-polygon test
  (a genuinely concave square, or a multi-lobed one that happens to look
  like a single ring), fall back to the ring node geometrically nearest the
  centroid — guaranteed inside-or-on the polygon, per the brief's own
  fallback rule.

### 3.3 The synthetic segment

For each unserved entry, in the **star** case (interior lines exist for
this square): one segment from the entry to the NEAREST NODE of the
square's own interior lines (not the nearest point on their geometry — the
brief says node, which keeps the synthetic segment's far end exactly
coincident with a real vertex the network already has, so it welds cleanly
with no new induced-junction logic needed). In the **no-interior-line**
case (the square has no mapped through-path at all — V2's shape): one
segment from EVERY unserved entry to the interior point (§3.2) — a literal
star, one spoke per entry, all meeting at the centre.

**Never a line where a mapped path already serves** — this is the served/
unserved test itself (§3.1); restated in the brief as a warning against
double-adding, not a separate rule.

Synthetic way id = `-(area's own way id)` (or, for a flattened relation
square, `-(the already-negative relation id)` — see §4, ids stay negative
either way, so this stays a simple negation, never a collision with a real
OSM id, which is always positive). **Open question for the implementer,
flagged rather than silently resolved:** the brief gives ONE id for
potentially SEVERAL synthetic segments per square (multiple unserved
entries in the star case). `Edge.way_ids: Vec<i64>` and the log's
`osm_way_ids` already tolerate a non-unique id appearing on more than one
row — nothing keys on way-id uniqueness downstream (`remove_duplicates`
keys on vertex pairs; `contract`'s self-loop log keys on position/length) —
so sharing one id across a square's several spokes is safe and reads as
"these all belong to the same square," which is probably the intent. Flag
it in review before relying on it for anything that DOES assume
uniqueness later (an editable-segment picker keyed by id, say).

Logged as rule `R-AREA`, one `LogRow` per synthetic segment: `action:
"square_entry_joined"`, `detail` naming the mode (`"star to interior node"`
/ `"star to centroid"` / `"star to nearest ring node (centroid outside)"`)
and the gap length, `at` the synthetic segment's own midpoint (existing
convention: every rule that draws something logs where, per R6.5 — S2 is
not an exception). Drawn distinctly in the cleanup-stage map (a step 3/
app concern — the atlas already colours rule kinds distinctly; R-AREA is
one more kind, not a new mechanism) and editable like any other segment —
meaning nothing about R5.2/6.4's manual-edit machinery needs to change,
since a synthetic segment is a normal `Edge` by the time cleaning runs; an
analyst's link/unlink/straighten already operates on edges, not on how
they were created.

### 3.4 Why the builder needs two passes for this specifically

`graph.rs`'s `from_ways` already streams every way twice for the base
network (count node usage, then emit edges) and a third time for F1g
(index streets before footways are classified) — a fourth pass is not a
new pattern, it is the same shape again. S2 cannot be resolved in either of
the EXISTING passes:

- **Pass 1** (classification + usage counting) cannot yet know a ring
  node is an "entry," because that requires already knowing which OTHER
  ways are `Include` and touch that node — which is what Pass 1 itself is
  computing, for every way, including the ones after this area in
  iteration order. A single linear pass cannot answer "does anything
  outside me touch my boundary" for a way near the start of the file about
  ways that appear later in it.
- **Pass 2** (edge emission) is too late to introduce a NEW area-derived
  vertex cleanly into the same node-sharing bookkeeping Pass 1 already
  finalised (`usage`, `vert_of`) — by Pass 2, `usage` is closed over and
  read-only by design (it decides where an existing way gets cut into
  edges; retrofitting it mid-pass for synthetic geometry that pass 1 never
  saw would re-open exactly the fragility the two-pass split was built to
  avoid).

So: a square-specific **Pass S1** (ring collection: for every pedestrian
area, record its ring node set and its own way id — cheap, no geometry
join yet) runs alongside Pass 1 (which already streams every way once);
Pass 1's own `usage` map, once complete, is enough to answer "does an
entry candidate touch a kept line outside the ring" by checking usage
counts / an explicit "touched by this way" set the same way fix 1/F1g's
orphan tracking already works. A square-specific **Pass S2** (entry/
interior-line resolution and synthetic segment emission) then runs after
Pass 1 completes and before Pass 2 finalises `usage` for the base network's
own edge-splitting — because a synthetic segment's endpoints (an existing
entry vertex, and either an interior line's node or the interior point)
need to be counted as additional "vertex-worthy" usage before Pass 2 decides
which nodes become real graph vertices, or the synthetic segment's own
endpoints won't be recognised as shared nodes and Pass 2 will silently
fail to connect them to anything. Concretely, this likely means S1/S2's
passes sit BETWEEN the existing Pass 1 and Pass 2, contributing their
synthetic segments' endpoint node ids into the same `usage` accounting
Pass 2 already reads — the exact mechanism (a new field alongside `usage`,
or synthetic ways injected into the same `ways()` stream as if they were
real) is an implementation decision for the coding stop, not fixed here;
either shape satisfies the constraint above.

The interior point (§3.2) is not an OSM node and has no node id — it needs
a synthetic one, allocated the same way F1g's split-edge midpoints already
allocate new vertices in `induce_junctions` (`net.verts.push(pt)`, `net.
adj.push(Vec::new())`, using the next `verts.len()` as the new index) —
except here it happens during the SQUARE passes, before `Net` itself is
assembled, so the exact allocation point again depends on whether the
implementation folds S1/S2 into `from_ways`'s existing vertex bookkeeping
or keeps a separate synthetic-vertex list merged in afterward.

### 3.5 Interaction with the pieces already built

- **V1/V1b (piece keeping):** a synthetic segment is a normal edge for
  connectivity purposes — if it is the ONLY thing joining a square's
  interior lines to the rest of the network, losing it (say, the rule
  disabled) could turn a served cluster into its own small piece, correctly
  subject to the same 500 m floor and study-touch test as anything else.
  No special-casing needed; V1/V1b already treat every edge the same
  regardless of origin.
- **Fix 6b:** unaffected — a square's synthetic segment does not interact
  with sidewalk-orphan reconnection; the two rules solve different
  problems (a square's entrance vs. a sidewalk's orphaned spur) and neither
  needs to know about the other. Worth a regression test only in that
  sense: adding S2 must not change fix 6b's own counts on a fixture with no
  squares in it.
- **F1g:** a synthetic segment is never itself a candidate footway (it has
  no `highway=footway` tag — it is not an OSM way at all), so it cannot be
  shadow-excluded. It COULD, in principle, sit within 15 m of a motor
  street and get indexed as part of a "kept line" for some OTHER footway's
  shadow test if it happened to be `is_motor_street`-classed — it never is
  (synthetic segments carry no highway tag, so `is_motor_street` returns
  false for them, same false result it gives any other non-motor line
  today). No interaction either way; worth one test confirming it,
  cheaply, since "silently wrong" here would be hard to notice later.

---

## 4. S3 — squares stored as relations

### 4.1 The query change, both fetch paths

Both places that talk to Overpass today ask for `way[highway]` only and
recurse down (`(._;>;)`) for member nodes — never a relation:

- `core/ss-cli/src/main.rs`'s `fetch()`: `way(around:R,lat,lon)[highway];
  (._;>;);out body;`
- `app/lib/overpass.dart`'s `fetchExtract` (per-study, tiled) and
  `fetchTileRaw` (per-region-cell): both `way[highway];(._;>;);out body;`
  inside a `[bbox:...]` filter instead of `around`.

All three become a UNION query, per the brief: `(way[highway];
relation[highway=pedestrian][type=multipolygon];);(._;>;);out body;` (the
`around`/`bbox` filter stays exactly where it already is, applied to the
whole union). `(._;>;)` already recurses into a relation's members
(the member ways) and then their nodes, with no query-shape change beyond
adding the relation clause — Overpass's recursion operator does not care
whether a member of the input set is a way or a relation.

### 4.2 Flattening a relation into a way, at fetch time

Response parsing gains a `type: "relation"` case everywhere it currently
handles only `"node"`/`"way"` (`ss-cli`'s `fetch()`, `overpass.dart`'s two
functions). For each relation with `tags.type == "multipolygon"` (or absent
`type` on a `highway=pedestrian` relation with only "outer" members — real
data is not always perfectly tagged; treat missing `type` as multipolygon
when every member's role is `outer` or `inner`, which is the only shape
S3 needs to handle: a relation with no `inner` members at all, or
occasionally one hole, never a general multi-outer multipolygon a mall
courtyard is unlikely to need):

1. Collect the relation's `outer`-role members (way references).
2. Chain them into one closed ring: each member way's own node list is a
   run; consecutive members are joined end-to-end by matching a shared
   endpoint node id (standard multipolygon ring assembly — most real
   squares are ONE outer way already, needing no joining at all; a ring
   split across two or three ways at survey boundaries is the only case
   that needs it). A relation whose outer members cannot be chained into
   one closed ring (a real data error, or a true multi-part multipolygon
   S3 does not attempt) is skipped and logged, not guessed at — matching
   the ring-must-close rule in §1.
3. Emit one synthetic way: `id = -(relation id)`, `nodes` = the assembled
   closed ring, `tags = {highway: "pedestrian", area: "yes"}` (the
   relation's own tags are not otherwise copied — S3 only needs enough for
   §1's "pedestrian area" test to recognise it; a name tag, if the
   relation carries one, is worth carrying through too so the app's
   existing "which square is this" labelling has something to show, but is
   not required for S1/S2 to function).
4. This synthetic way is added to the extract's `ways` exactly like a real
   one — "the engine's extract format does not change" holds because
   nothing downstream of the extract file needs to know a way was ever a
   relation; `RawWay`'s shape (`id`, `nodes`, `tags`) already fits.

### 4.3 `ss-extracts/build_cells.py`

Confirmed in step 1b (read-only check, still true): `build_cells.py`
already keeps every tag on every `highway`-tagged WAY unfiltered — but it
never asks osmium for relations at all (`WayPass` only visits ways). It
needs the equivalent of §4.2 added: either a `RelationPass` using
`osmium`'s own multipolygon assembly (`osmium.area.MultipolygonManager` /
the `osmium.SimpleHandler` area callback — osmium already implements
exactly this ring-joining algorithm for area assembly, so this is very
likely a call into that rather than hand-rolling §4.2's chaining logic a
second time in Python) or a direct port of §4.2's simpler chain-the-outer-
members logic if the pre-built Philippine cells' own relations turn out to
all be single-way rings in practice (worth checking against the actual
`.osm.pbf` before choosing — osmium's own assembler is the safer default
if the check is inconclusive). Either way, the OUTPUT is the same
synthetic-way shape as §4.2, written into `cell["ways"]` alongside the real
ones, so a cell file gains synthetic square ways the same way it already
gains everything else.

### 4.4 Region top-up: merging into existing cells

A **top-up query** is the relation-only half of §4.1's union, scoped to a
region's existing bounding box (or per-cell, matching how `downloadRegion`
already fetches cell-by-cell — smaller requests survive Overpass's public
timeouts better than one big one, the exact reasoning `overpass.dart`'s own
header comment already gives for tiling): `relation[highway=pedestrian]
[type=multipolygon](bbox:...);(._;>;);out body;` — no `way[highway]`
clause at all, since the region's streets are already on disk and this is
only filling in what §4.1's ORIGINAL download, run before S3 existed,
never asked for.

For each cell the top-up touches: read the existing `c{la}_{lo}.json.gz`
(the same `{source, timestamp, nodes, ways}` shape `regions.dart` already
writes), flatten this cell's share of the relation results per §4.2,
APPEND the synthetic ways and any new nodes they reference to the cell's
existing `nodes`/`ways` lists (never replace — the cell's real street data
must survive untouched), and re-write the same file. A relation whose
outer ring crosses a cell BOUNDARY needs the same "which cells does this
way's bbox touch" logic `build_cells.py`'s own `main()` already has
(`touched` cell computation, §L96–106 there) applied to the assembled
ring's bbox, so a square is not silently dropped from one side of a cell
seam.

**What the manifest records.** `Region.toJson()`/`fromJson()`
(`app/lib/regions.dart`) gains one field: `squares` (the brief's own name;
an int flag, `0`/`1` — not a boolean, matching how the rest of the schema
already prefers plain JSON-safe primitives over Dart bools where a future
field might need a richer state, e.g. `2` for "partially applied, retry
failed cells", mirroring how `failed`/`complete` already track partial
download state instead of a single bool). `0` (or the field absent, for
every region downloaded before this exists — `Region.fromJson`'s existing
`?? 1067` style backward-compatible defaulting pattern applies) means "not
yet checked for relation squares"; `1` means the top-up has run.

**Where the UI hook stops and step 3 begins.** The brief's own S3 text
bundles "the Regions card offers *Update squares*" into this same
paragraph, but that action is a button in `RegionsScreen` calling a new
`topUpSquares(region)` function that does exactly §4.4 above — the button
and its progress UI are app-screen work (step 3, alongside the pin-screen
switch and the `_ped` id changes already slated there), not this design.
What step 2 needs to land is the top-up FUNCTION itself (`regions.dart` or
a sibling file) and the manifest field it writes, so step 3 has something
to call.

---

## 5. V2 — Venice's 54 squares with no drawn line

Not a separate mechanism: V2 is the "no interior line" branch of §3.3
(every one of its unserved entries gets a spoke to the interior point) —
the brief says so directly ("S2's join-to-centre is enough; no centreline
extraction is needed"). Nothing to design beyond confirming S2 covers it,
which the fallback-to-centroid path in §3.2/§3.3 already does by
construction. Worth a dedicated FIXTURE test regardless (§6), because it is
the shape most likely to be gotten wrong first (a square with entries and
NO interior line is the case every "just connect to the nearest interior
node" implementation forgets to guard).

## 6. V3 — Venice's 83 relation squares

Not a separate mechanism either: once §4's fetch produces a flattened
synthetic way for each of Venice's 83 relation squares, S1/S2 treat it
exactly like any directly-mapped `area=yes` way — nothing in §3 cares how a
ring arrived. The brief's own caveat stands unresolved until real data is
in hand: "whether they hold drawn lines cannot be known until they are
downloaded" — some of the 83 may turn out to be V2-shaped (no interior
line, pure star) and some S1-shaped (real paths crossing them, like San
Marco likely is); step 2's implementation will find out empirically once
S3 actually fetches them, not from this design.

---

## 7. Every test to be written

One fixture per rule/edge case, matching this engagement's own established
pattern (one test per numbered rule, `lib.rs`'s `#[cfg(test)] mod tests`
unless noted):

1. **`s1_path_drawn_across_a_square_survives_unchanged`** — a square with
   ONE mapped through-path (a footway sharing two ring nodes) and no other
   change: the path appears in `res.segs` exactly as it would with S2 off,
   proving S1 needed no new code (a regression guard on the "S1 is a
   consequence of S2" claim in §2, not a rule with its own logic to break).
2. **`s2_served_entry_left_alone`** — a square whose one entry IS touched by
   an interior line: assert zero `R-AREA` log rows and that the entry's
   vertex degree matches what the mapped path alone would give (no
   synthetic segment silently added on top of a path that already serves).
3. **`s2_unserved_entry_joined_to_interior_line_node`** — a square with TWO
   entries, one served (interior line touches it) and one unserved: assert
   exactly one `R-AREA` row, its `at` coordinate near the unserved entry,
   and that the synthetic segment's far endpoint is exactly the interior
   line's nearest node (not a new point on its geometry).
4. **`s2_no_interior_line_stars_to_centroid`** (V2's shape) — a convex
   square with entries but no interior line at all: assert one `R-AREA` row
   PER entry, every synthetic segment's far endpoint at the same
   coordinate (the centroid), and that coordinate passes the point-in-
   polygon test.
5. **`s2_concave_square_centroid_outside_falls_back_to_nearest_ring_node`**
   — a deliberately concave ring (an L- or U-shaped campo) whose vertex-
   average/simple centroid falls outside its own outline: assert the
   fallback interior point is a ring node, and that it is the ring node
   geometrically nearest the (outside) centroid, not an arbitrary one.
6. **`s2_entry_with_no_touching_line_is_not_a_square_concern`** — a ring
   node with no line touching it anywhere: assert no `R-AREA` row is
   generated for it (an entry needs SOME line touching it to exist as an
   entry at all; ring geometry alone is not enough).
7. **`s2_never_duplicates_a_line_that_already_serves`** — an entry served by
   TWO different interior lines (over-determined on purpose): assert still
   zero synthetic segments there, not one per interior line.
8. **`s2_deterministic_entry_order`** — a square with several unserved
   entries: run twice, assert the resulting `R-AREA` log rows (and their
   synthetic way ids/order) are byte-identical — the brief's own
   "deterministic (entries sorted by node id)" requirement, tested
   directly rather than assumed from the sort call existing.
9. **`s2_synthetic_segment_does_not_perturb_v1b_in_study_numbers`** — same
   bitwise technique V1b's own test already uses: a square whose synthetic
   segment is the ONLY thing connecting an in-study cluster to a piece that
   would otherwise be a separate (and possibly out-of-study) piece; assert
   the in-study segments' analysis values are unaffected by whether that
   square is present, when it should be, and ARE correctly connected when
   the square makes them reachable that otherwise would not be — this is
   the test most likely to catch a subtle ordering bug between §3.4's new
   passes and V1/V1b's own piece-keeping, since it is the first rule to add
   graph-connecting edges this late in the pipeline.
10. **`s3_relation_square_flattened_at_fetch_matches_a_directly_mapped_one`**
    (an `ss-cli`/`main.rs`-level test, or a `model.rs` unit test on the
    flattening function directly, depending on where §4.2's logic ends up
    living) — a synthetic relation-derived extract and a hand-built
    directly-mapped `area=yes` extract with the SAME ring: assert the two
    produce byte-identical `Net`s (same vertex count, same edge set) once
    built — proves flattening is truly format-transparent to everything
    downstream, not just "looks right."
11. **`s3_multi_way_outer_ring_chains_correctly`** — a relation whose outer
    boundary is split across two member ways meeting at one shared node:
    assert the flattened synthetic way's node list is one correctly
    ordered closed ring, not two disconnected fragments.
12. **`s3_unchainable_relation_is_skipped_and_logged_not_guessed`** — a
    relation whose outer members do NOT close into one ring (a deliberately
    broken fixture): assert it produces no synthetic way and a logged
    warning, never a best-guess partial ring.
13. **Vehicular unaffected** — the same byte-identity proof this whole
    engagement has used at every step (`main`'s `ss-cli` vs this branch's,
    vehicular, `singapore.json`, every output file `cmp`'d): a square is
    correctly a void for cars, and adding S1–S3 must not move a single
    vehicular byte, same as V1/V1b/F1g never did.
14. **`analyze.rs` 0 lines** — the standing rule, not a new one; still
    checked and still expected to hold, since S2's synthetic segments are
    ordinary edges by the time analysis ever sees them.
15. **F1g/6b non-interaction** — per §3.5, one small fixture confirming a
    synthetic segment is never F1g-shadow-excluded and never disturbs fix
    6b's own orphan count on a square-free fixture.
16. **`region_top_up_merges_without_disturbing_existing_cell_data`** (Dart,
    `regions_test.dart` or sibling) — a fixture cell file with known
    streets, top-up adds squares, assert the original street ways/nodes are
    byte-identical before and after and the new squares are present
    alongside them; assert `region.json`'s `squares` field flips `0` → `1`
    only after every touched cell's top-up succeeds (matching how
    `complete`/`failed` already model partial-download state, so a
    half-finished top-up is visible and resumable the same way a
    half-finished region download already is).
