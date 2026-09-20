# Walkable network — step 2 design: squares (S1–S3, V2, V3), 20 September 2026

Punchlist P21. Covers `docs/pedestrian-network-2026-09-20.md` §2's S1–S3
and §6's V2/V3: keeping every drawn path across a square (S1, already
done — nothing to design), joining a square's unserved entrances (S2),
downloading squares stored as relations (S3), and the two Venice-specific
consequences of S2/S3 (V2, V3).

**Revision, architect review (`docs/pedestrian-network-2026-09-20.md`
§10): approved with six changes, folded into this document and now
implemented as revised** —
**A** (the id scheme's arithmetic was wrong: `−(−R) = +R`, a positive,
real OSM id — disjoint negative spaces instead, §4.4);
**B** (one spoke per touching LINE, not per ring node — group by way and
5 m ring-contiguity, §3.3);
**C** ("interior" means a segment MIDPOINT strictly inside, ≥0.5 m from
the ring — a line running along the boundary is not interior, §3.1);
**D** (a spoke must stay inside its own square — quarter-point sampling,
retry the next-nearest interior node up to three times, else log
`square_entry_unjoined`, §3.3);
**E** (a better degenerate-centroid fallback: the midpoint of the widest
interior interval of a horizontal scanline through the ring's bbox
centre, strictly inside by construction — a ring node only as the very
last resort, §3.2); and
**H** (relation flattening moves ONCE into the engine's own extract
loader — the extract format gains a raw, unassembled `relations` array;
`ss-cli`, `overpass.dart` and `build_cells.py` only change the query and
carry relations + member ways through unmodified, no ring-assembly code
outside Rust, §4). This supersedes this document's original "flatten at
fetch" text in §4.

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

- **Candidate entry node**: a ring node `ri` that is also a node of some
  kept line OUTSIDE the polygon (not the ring's own boundary way) — a
  normal `Selection::Include` edge, per the existing pedestrian selection.
- **Interior line (change C):** a kept line with at least one of its OWN
  SEGMENTS whose MIDPOINT is strictly inside the polygon — point-in-polygon
  (§3.2) AND at least 0.5 m from the ring (a point on the boundary, or a
  hair's breadth inside it from floating-point noise, does not count). A
  line that runs BETWEEN two ring nodes but stays ON the boundary the whole
  way (rare, but the brief's own correction: "a line that runs along the
  boundary is not interior") fails this test correctly, because none of its
  segment midpoints are ever far enough from the ring. A mapped through-path
  that actually cuts across the square (Trafalgar Square's 49 crossing
  footways) passes it easily — its own middle is nowhere near the edge.
- **Entry group (change B):** candidate entry nodes are grouped by (a) which
  kept way makes them a candidate, together with (b) contiguity along the
  ring — two candidates within 5 m of each other measured along the ring
  (not straight-line distance) are one group, whether or not they come from
  literally the same way (a street that changes name or gets split at a
  node as it runs along a square's side must not produce a fan of separate
  spokes). One spoke is ever drawn per group, not per node — a street
  running along a square's edge shares several consecutive ring nodes, and
  a spoke from each would be a fan of angular slivers into the centre.
- **Served group**: a group where some interior line touches ANY node in
  the group. Left alone — S1 already carries it.
- **Unserved group**: a group with no interior line touching any of its
  nodes. Produces exactly one synthetic segment (§3.3), from the group's
  member NEAREST the target (interior-line node or interior point) — not
  an arbitrary or first-seen member.

A ring node touched by no line at all is not a candidate and contributes
nothing (correctly ignored) — matters for V2's compact squares, where most
of the ring never touches a street at all.

### 3.2 Point-in-polygon and the interior point

Two small, self-contained geometry primitives, new to `geo.rs` (no
existing point-in-polygon or centroid helper today — checked directly):

- **Point-in-polygon**: standard ray casting (odd-even rule) over the
  ring's projected `Vec<Pt>`, O(ring length) per query — cheap; a square's
  ring is tens of nodes, and this never runs in a hot per-metre loop the
  way fix 6b/F1g's 15 m grids do.
- **Distance-from-ring**: minimum point-to-segment distance over every ring
  edge — used for change C's 0.5 m interior buffer and change D's spoke
  validation; the same `point_seg_dist` primitive F1g's `ShadowGrid`
  already has, reused rather than reimplemented.
- **Interior point (change E, the brief's own fallback withdrawn and
  replaced):** try the ring's centroid first (simple polygon centroid
  formula, not the vertex average). If it fails the point-in-polygon/0.5 m
  test (a concave campo), take a horizontal scanline through the Y
  coordinate of the ring's bounding-box centre, compute every interval
  where that line is inside the polygon, and use the MIDPOINT OF THE
  WIDEST such interval — strictly interior by construction (it is, by
  definition, in the middle of the polygon's own cross-section at that
  height), so no separate inside check is needed on the result. **A ring
  node — geometrically nearest the bbox-centre Y on the scanline, i.e. the
  brief's original fallback — is now the LAST resort only**, used solely
  if the scanline itself degenerates (a ring with a self-intersection, or
  fewer than 3 usable vertices after projection — pathological input, not
  a normal square).

### 3.3 The synthetic segment

For each unserved group (§3.1), in the **star** case (interior lines exist
for this square): one segment from the group's nearest member to the
NEAREST NODE of the square's own interior lines (not the nearest point on
their geometry — coincident with a real vertex, so it welds with no new
induced-junction logic). In the **no-interior-line** case (V2's shape): one
segment from EVERY unserved group to the interior point (§3.2) — a literal
star.

**Change D — a spoke must stay inside its own square.** Sample the
candidate spoke at its quarter points (25/50/75% along its length,
computed on the straight line from group-member to target — spokes are
drawn straight, never routed); if ANY sample fails the point-in-polygon
test, the straight line has left the square (a concave campo where the
naive nearest node is across a notch, not through open ground) — retry
with the next-nearest interior-line node, up to three candidates total. If
none of the three keep the spoke inside, skip this group entirely and log
`square_entry_unjoined` (§ below) instead of drawing a line that visibly
crosses the square's own wall. Holes (a fountain ring inside a plaza,
`role=inner`) are ignored for the inside test in v1 — a spoke could, in
principle, cross a hole; accepted as a known v1 limitation, not silently
worked around.

**Never a line where a mapped path already serves** — the served/unserved
test itself (§3.1); restated in the brief as a warning against
double-adding, not a separate rule.

**Change A — the id scheme (corrected arithmetic).** The original design's
`-(area's own way id)` is wrong the moment the area IS a flattened
relation: negating an already-negative id gives back a POSITIVE number,
landing in real OSM way-id space and colliding with whatever real way
happens to have that id. Disjoint negative spaces instead, none of them
ever reachable by negating a real (always positive) OSM id:

| what | id |
|---|---|
| a flattened relation's ring (§4.2), relation id `R` | `-(10^12 + R)` |
| spokes of a directly-mapped square, way id `W` | `-(2×10^12 + W)` |
| spokes of a relation-derived square, relation id `R` | `-(3×10^12 + R)` |

One id shared across ALL of a square's own spokes (confirmed intentional:
"these belong to square X" is exactly what a GIS user selecting by id
wants). `Edge.way_ids`/the log's `osm_way_ids` already tolerate a non-
unique id on more than one row (`remove_duplicates` keys on vertex pairs;
`contract`'s self-loop log keys on position/length) — sharing is safe.
**Test (§7): no synthetic id is ever positive**, over every id scheme and
a range of plausible relation/way ids including ones close to 10^12
boundaries.

Logged as rule `R-AREA`, one `LogRow` per synthetic segment: `action:
"square_entry_joined"` (or `"square_entry_unjoined"` for change D's skip
case, `at` the unreachable group's own location, no segment drawn),
`detail` naming the mode (`"star to interior node"` / `"star to centroid"`
/ `"star to scanline midpoint"` / `"star to nearest ring node (scanline
degenerate)"`) and the gap length, `at` the synthetic segment's own
midpoint (existing convention: every rule that draws something logs where,
per R6.5). Drawn distinctly in the cleanup-stage map (a step 3/app
concern — the atlas already colours rule kinds distinctly) and editable
like any other segment — nothing about R5.2/6.4's manual-edit machinery
changes, since a synthetic segment is a normal `Edge` by the time cleaning
runs.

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

### 4.2 Change H — flatten relations ONCE, in the engine's own loader

The original design (§4.2, withdrawn) put ring-assembly at EVERY fetch
site — `ss-cli` (Rust), `overpass.dart` (Dart, twice) and `build_cells.py`
(Python): the same algorithm, three languages, three chances to disagree
on an edge case. Instead, **the extract format itself gains a second, raw,
optional array**: `relations: Vec<RawRelation>` alongside `nodes`/`ways`,
where `RawRelation { id, tags, members: Vec<RelMember> }` and `RelMember {
type, ref, role}` — exactly Overpass's own relation shape, unassembled.
Every fetch site's job shrinks to: add the relation clause to the query
(§4.1), and copy `type: "relation"` elements into this new array (and their
member ways into the ordinary `ways` array, since `(._;>;)` already pulls
them down) — de-duplicated by id the same way `ways`/`nodes` already are
(a member way of two different regions' relations, or a relation touching
two adjacent fetch tiles, must not appear twice). No geometry, no ring
logic, in Dart or Python at all.

**Ring assembly happens once**, in `core/ss-core/src/model.rs`'s own
extract loader (`stream_extract`'s `ExtractVisitor`, and the in-memory
`Extract` path `from_extract` also uses): for each `RawRelation` whose
`tags.type == "multipolygon"` (or absent `type`, if every member's role is
`outer`/`inner` — real data is not always perfectly tagged), collect its
`outer`-role members' node lists (looked up from the SAME extract's `ways`
by id — needs those member ways loaded first, or held by id until they
are, for the streaming case) and chain them into one closed ring by
matching shared endpoint node ids (most real squares are already one outer
way; a ring split across two or three ways at a survey boundary is the
only case needing real chaining). A relation that cannot be chained into
one closed ring is skipped and logged, not guessed at. The assembled ring
becomes one synthetic `RawWay`: `id = -(10^12 + relation id)` (change A),
`tags = {highway: "pedestrian", area: "yes"}` plus the relation's own
`name` if it has one, injected into the SAME way stream `graph.rs`'s
builder already consumes — from the builder's point of view, a relation
square and a directly-mapped one are indistinguishable, which is the
entire point of doing this once.

**Streaming detail**: `Net::from_extract_file` already reads the file
multiple times (once per builder pass, per F1g's own precedent). Relation
assembly needs one more small read beforehand — collecting only the node
lists of ways referenced as relation members (typically a handful of ways
per relation, cheap even with hundreds of relations) — then the synthetic
ways it produces are fed into the SAME `ways()` callback abstraction the
rest of the builder already uses, alongside the real ones streamed from
disk; nothing downstream needs to know which ways came from disk and which
were assembled.

### 4.3 `ss-extracts/build_cells.py`

Confirmed in step 1b (read-only check, still true): `build_cells.py`
already keeps every tag on every `highway`-tagged WAY unfiltered — but it
never asks osmium for relations at all (`WayPass` only visits ways). Per
change H, it needs only a `RelationPass` (osmium already visits relations
via `SimpleHandler.relation()`) collecting each `highway=pedestrian`
multipolygon relation's raw id/tags/members — NOT assembling anything —
and writing them into a new `cell["relations"]` list alongside
`cell["ways"]`, in the same `{id, tags, members}` shape §4.2 defines. The
member ways it references must already be in `cell["ways"]` (osmium's own
way-then-relation pass ordering, or a small member-way filter added to
`WayPass`, guarantees this) so the engine's loader can resolve them the
same way it does for a live fetch.

### 4.4 Region top-up: merging into existing cells

A **top-up query** is the relation-only half of §4.1's union, scoped to a
region's existing bounding box (or per-cell, matching how `downloadRegion`
already fetches cell-by-cell): `relation[highway=pedestrian]
[type=multipolygon](bbox:...);(._;>;);out body;` — no `way[highway]`
clause, since the region's streets are already on disk. Per change H, the
top-up's OWN job is just as thin as the main fetch's: parse the response's
relations + member ways, no assembly.

For each cell the top-up touches: read the existing `c{la}_{lo}.json.gz`
(the same `{source, timestamp, nodes, ways}` shape `regions.dart` already
writes, now optionally carrying `relations` too), APPEND the new raw
relations and any new member ways/nodes they reference to the cell's
existing lists (de-duplicated by id; never replace — the cell's real
street data must survive untouched), and re-write the same file. A
relation whose members' combined bbox crosses a cell BOUNDARY needs the
same "which cells does this touch" logic `build_cells.py`'s own `main()`
already has (`touched` cell computation) applied to that bbox, so a square
is not silently dropped from one side of a cell seam. Assembly of these
raw relations into synthetic ways happens later, in the engine's loader
(§4.2), exactly once, whenever a study actually reads the cell — never in
`regions.dart` itself.

**What the manifest records.** `Region.toJson()`/`fromJson()`
(`app/lib/regions.dart`) gains one field: `squares` (the brief's own name;
an int flag, `0`/`1`, matching how `failed`/`complete` already track
partial state as plain ints/bools rather than a richer enum). `0` (or the
field absent, for every region downloaded before this exists —
`Region.fromJson`'s existing backward-compatible defaulting pattern
applies) means "not yet checked for relation squares"; `1` means the
top-up has run.

**Where the UI hook stops and step 3 begins.** The brief's own S3 text
bundles "the Regions card offers *Update squares*" into this same
paragraph, but the button and its progress UI are `RegionsScreen` work —
explicitly OUT of this step's allowed app surface (`overpass.dart`/
`regions.dart` and their tests only, no screens). What step 2 lands is the
top-up FUNCTION itself (`regions.dart`'s `topUpSquares(region)`) and the
manifest field it writes, so step 3 has something to call.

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
5. **`s2_concave_square_centroid_outside_falls_back_to_scanline_midpoint`**
   (change E) — a deliberately concave ring (an L- or U-shaped campo) whose
   centroid falls outside its own outline: assert the interior point used
   is the midpoint of the widest interior interval of the horizontal
   scanline through the ring's bbox centre, that it independently passes
   point-in-polygon, and that it is NOT the plain centroid. A second case
   (a genuinely degenerate ring — self-intersecting or under 3 usable
   vertices) asserts the further fallback to the nearest ring node fires
   only there.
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

**Added per the architect's review (changes A–E; H covered by 10–12 above,
now written against the raw-`relations` design):**

17. **`s2_no_synthetic_id_is_ever_positive`** (change A) — every id scheme
    (way-square spoke, relation-square ring, relation-square spoke) run
    across a range of way/relation ids including values just below and at
    the 10^12/2×10^12/3×10^12 boundaries: assert every resulting synthetic
    id is negative. A second assertion: a way-square whose OWN id happens
    to equal a relation id used elsewhere in the same fixture produces
    DIFFERENT synthetic ids (the disjoint-space property, not just "some
    negative number").
18. **`s2_one_spoke_per_touching_line_not_per_ring_node`** (change B) — a
    single street sharing FOUR consecutive ring nodes (mapped as a square
    edge running flush with the street for several nodes): assert exactly
    ONE synthetic spoke, not four, and that it starts from the entry-group
    member nearest the target. A second fixture: two DIFFERENT streets each
    touching the ring within 5 m of each other along it (not the same way):
    assert whether this counts as one group or two is decided by the
    contiguity rule, not by "same way", i.e. also collapses to one spoke.
19. **`s2_interior_line_must_actually_cross_not_hug_the_boundary`** (change
    C) — a footway sharing two ring nodes but whose entire path runs
    exactly along the ring between them (a mapper who traced the square's
    own edge as a separate way): assert it does NOT count as an interior
    line (none of its segment midpoints clear the 0.5 m buffer), so its two
    shared nodes are treated as ordinary (served, by each other — see
    below) entries, not as evidence of an interior line existing.
20. **`s2_spoke_retries_next_nearest_node_then_skips_and_logs_unjoined`**
    (change D) — a concave square where the naive nearest interior-line
    node sits across a notch (a straight spoke to it would exit the ring):
    assert the first candidate is rejected by quarter-point sampling and a
    LATER candidate (up to the 3rd-nearest) is used instead, when one
    passes. A second fixture where NONE of the 3 nearest candidates keep
    the spoke inside: assert no segment is drawn and `square_entry_unjoined`
    is logged with the unreached group's location.
21. **Squares census (report only, not a pass/fail test)** — over each
    re-fetched city: count and report squares with ZERO entries (no line
    touches the ring anywhere) and squares sharing an edge with another
    square (two ring boundaries running coincident, or a shared node
    sequence) — the owner's own instruction, to decide from real numbers
    whether adjacency needs a rule of its own; not assumed here.
