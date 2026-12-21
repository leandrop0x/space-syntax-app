# Space Syntax Engine Methods Specification

**Version 0.1 (draft) — 2026-08-20**
**Status:** for review, then freeze. Changes after freeze require a version bump recorded in every study manifest.

---

## 0. How to use this document

This specification defines the analysis pipeline for an on-device space syntax application. It is written to be implemented by a developer or an AI coding assistant **without further design decisions**. Rules:

1. **Do not invent parameters.** Every numeric threshold is in §6 (Table 2). If a needed parameter is missing, stop and flag it — do not guess.
2. **depthmapX is the oracle — pinned to v0.9.1 (2026-08-09), source-verified 2026-08-22.** Where this document says "mirror depthmapX," the authoritative definition is the behavior of `depthmapXcli` **v0.9.1**, recorded in every manifest. NOT "latest": depthmapX resumed development in 2026 after five dormant years (v0.8.0 2020 → v0.9.0 2026-07-27 → v0.9.1 2026-08-09), and those releases changed results — v0.9.0 fixed a SalaScript sign bug that had negated results on macOS/Linux and altered entropy in the last bit; v0.9.1 corrected axial Integration [P-value] and RA [Penn]. **Verified against the tag**: `salalib/segmmodules/segmtulip.cpp` is byte-identical between v0.8.0 and v0.9.1, so the tulip conventions this engine mirrors (semicircle bins `bins/2+1`; `extradepth = floor(angle_units × bins × 0.5)`; readback `TD / ((bins−1) × 0.5)`; unhalved unweighted choice) are unchanged across the reawakening. The v0.9.x fixes live in `genlib/pafmath.h` (`log2` → `pafLog2`, to stop MSVC/clang overload resolution silently substituting the C++11 intrinsic), which feeds the Hillier–Hanson `dvalue`/`pvalue` and entropy measures — **axial**, not segment tulip. The rig must still record the exact tag and re-validate on any bump. The authority is depthmapXcli together with its source library `salalib` — in particular the segment/tulip analysis modules (`salalib/segmmodules/`, e.g. `segmtulip.cpp`). Where prose here and depthmapX behaviour disagree, depthmapX wins and this document must be corrected.
3. **Every stage has acceptance tests (§12).** A stage is not done until its tests pass.
4. Work the stages in order (§3). Each stage's output format is defined so stages can be built and tested independently.

### 0.3 Licence and provenance of the analysis code

**Owner's intent, stated 2026-08-23: the app is free on the App Store, never
sold, and the source will be opened.** That settles most of what follows.

depthmapX and its library `salalib` are **GPLv3**. §8.1a's traversal — the
bucket queue, the per-radius coverage mask, the direction semantics, the
tie-breaks, the leaf-walk choice — was written by reading
`salalib/segmmodules/segmtulip.cpp` and following it deliberately and closely,
because producing the same numbers as the field's published work means computing
the same thing, not something merely defensible.
`core/ss-core/src/analyze.rs` says so in its own header.

**The copyleft obligation is therefore not a problem — it is the plan.**
`core/` is licensed under **GPL-3.0-or-later** (`core/Cargo.toml`, `core/LICENSE`),
with full attribution headers in `core/ss-core/src/analyze.rs` crediting
Alasdair Turner, Tasos Varoudis, Petros Koutsolampros, and the depthmapX
development team at UCL. Nothing is lost: the app is free, and an auditable
open engine is the whole point of a tool meant to be citable.

**One narrow issue remains: GPLv3 and the App Store.** Apple's terms impose
usage restrictions — device counts, DRM — that GPLv3 §7 does not permit a
distributor to add. This is not theoretical: VLC was pulled from the App Store
in 2011 over exactly this, and returned only after VideoLAN relicensed. The
standard remedy is an **additional-permission / App Store exception** under
GPLv3 §7, granted by the copyright holders.

For this project that means asking the rights-holders in
`salalib/segmmodules/segmtulip.cpp`:

- **Tasos Varoudis** — maintainer since 2011, copyright on most of `salalib`
- **University College London / Alasdair Turner** — © 2000–2010, the original
- **Petros Koutsolampros** — © 2017–2018 on that file

**Recommended action.** Write to Tasos Varoudis first. The ask is small and the
posture is good: a free, open-source, GPLv3 app that credits depthmapX
prominently, validates every number against depthmapXcli, and publishes the
comparison. Ask whether he is comfortable, and whether an App Store distribution
exception is possible. Given the project is being written up for the Space
Syntax community anyway (see `docs/porting-depthmapx.md`), this is a
collaboration to open rather than a permission to extract.

Fallbacks if that stalls: distribute outside the App Store (TestFlight, direct
install) while the source stays GPLv3 and freely buildable; or re-derive the
traversal from §8.1a, which is written to be implementable without reading
salalib.

Running `depthmapXcli` as a validation oracle (§12.1) raises no question at all.
That is using the program, which is what it is for.

Nothing here is legal advice. Whichever way it goes, the credit in §14 and in
the app's Credits screen stands on its own merits.

---

## 1. Background and definitions

- **Road centre line (RCL):** street network geometry where each street is a polyline, sourced from OpenStreetMap (OSM).
- **Segment:** the portion of a street between two junctions (graph nodes of degree ≠ 2). Segments are the units of analysis.
- **Segment map:** the set of segments plus their connectivity, including explicit *unlinks* where lines cross in plan but are not connected (bridges, tunnels).
- **Angular (least-angle) analysis:** shortest paths minimise cumulative angular deviation rather than distance. Reference: Hillier & Iida (2005).
- **Tulip analysis:** depthmapX's discretised angular analysis. Angular turn cost is binned; the standard precision is **1024 bins** ("T1024"). This engine must reproduce tulip-1024 behavior, including its binning and rounding, from the salalib source. Do not implement continuous angles.
- **Radius (metric):** analysis restricted to the sub-network within a metric distance of each origin segment, measured along the network, exactly as salalib implements metric radius for segment maps. Mirror salalib's rules for how a segment's position is measured and whether boundary segments are included — do not decide these independently.
- **NACH / NAIN:** normalised angular choice / integration. Reference: Hillier, Yang & Turner (2012), *Normalising least angle choice in Depthmap...*, JOSS 3(2). Formulas in §8.2.

---

## 2. Coordinate reference systems

- All geometry processing and all metric thresholds operate in a **projected CRS in metres**.
- **The projection follows the study, not the app's home country** (verified worldwide, 2026-08-22): longitude selects the UTM zone, latitude the hemisphere, so a study in Sydney is measured in EPSG:32756, one in Reykjavik in 32627, one in Ushuaia in 32719. Round-trip accuracy was measured at ten locations spanning both hemispheres and 70 degrees of latitude: worst case **0.78 mm** (Tromso, 69.6 N); metric fidelity over a 2 km analysis radius is within 0.2% everywhere tested.
- **Scale distortion is bounded and documented.** Measured against ellipsoidal (Vincenty) distances: -0.040% on the central meridian (this is k0 = 0.9996), crossing zero near 180 km out, and about +0.09% at the zone edge (~323 km). Because the zone is chosen from **each study's own pin**, and a study spans at most 2 x R_max, the realistic worst case is about **0.1% - one metre per kilometre - an order of magnitude below OSM's own positional accuracy**. This is why the zone must never be pinned to a downloaded region or a home country: a study far from that zone's central meridian would accumulate error (at 431 km it reaches +0.19%).
- **Polar limit:** UTM is defined only between 80 S and 84 N. Beyond that the app flags the study rather than returning quietly wrong distances (`utm_ok` in the load payload; the northernmost permanent settlement is around 82.5 N, so no real street network is excluded).
- CRS selection: the UTM zone containing the pin (WGS84 / UTM, EPSG 326xx / 327xx). For the Philippines this is **EPSG:32651** (UTM 51N).
- If the fetch extent crosses a UTM zone boundary, use the zone containing the pin for the whole study (acceptable distortion at these extents); record the EPSG code in the manifest.
- Exports carry the projected CRS; the manifest records the EPSG code (§10).

---

## 3. Pipeline stages

```
S1 Scoping        pin + study radius → fetch extent
S2 Acquisition    OSM extract for extent (tags per §4)
S3 Topology       shared-node graph; grade separation preserved (§5)
S4 Cleaning       automatic simplification per §6, with audit log
S5 Segmentation   cleaned RCL → segment map (§7)
S6 Analysis       tulip-1024 angular analysis at all radii (§8)
S7 Normalisation  NACH / NAIN per segment per radius (§8.2)
S8 Outputs        clip to study area; write results + bundle (§9–10)
```

### S1 Scoping

- Inputs: pin (lat/lon), study radius `S` metres (user choice: 1000 / 2000 / 5000 / custom).
- Fetch extent (practice rule): the analysed map extends to **2 × R_max** around the pin, where `R_max` is the largest finite radius analysed (a 5 km analysis requires a 10 km map; 3 km requires 6 km) — and never less than `S + R_max` so the study area always keeps a full R_max of hinterland. `buffer_factor` (Table 2) is the ×2 multiplier. Rn handling per §8.4.
- Analysis is computed over the **full fetched network**; results are reported/exported only for segments whose midpoint lies within the study area (§9.1).

### S2 Acquisition

**Downloaded regions (R2.2, issue #25).** The analyst may download an area
once — anywhere in the world — and every study whose map falls inside it then
loads from disk. Regions are stored in the same 0.05-degree gzipped cell
format as the pre-built Philippine extracts, so there is one loader path, and
a study assembles only the cells its extent overlaps (a 50 km region is far
too large to hold in memory; a 4 km study needs a handful of cells). Each
cell is written as it arrives, so an interrupted download keeps what it got
and a retry skips what is already on disk. Source priority for any study:
**downloaded region -> valid local cache -> pre-built static cells ->
Overpass tiled sipping.** The manifest records which region and OSM vintage
fed the study.

**Pre-built coverage check (R2.3, build 52).** Before asking GitHub for any
pre-built cell, the app reads `coverage.json` from the `extracts` release (kept
on the device for a week; written by ss-extracts' `build_cells.py` /
`make_coverage.py`): the covered regions, on the 0.05-degree grid, and the
name of every cell that exists. A study uses pre-built cells only if **every**
cell its extent touches lies wholly inside a covered region; then only listed
cells are fetched, and unlisted cells inside a region are empty ground (what
their 404 used to mean). Otherwise, including a study that straddles a coverage
edge, the whole extent goes to Overpass with no GitHub requests. Without a
readable coverage file the app probes every cell, as before build 52. The
data a study receives inside coverage is unchanged; a straddling study now gets
the complete network instead of a partial one.

- Source: OSM via Overpass API (online mode) or a previously cached extract (offline mode). Cache every extract with its timestamp; the manifest records source and timestamp.
- Retain per-way tags: `highway`, `name`, `ref`, `oneway`, `junction`, `bridge`, `tunnel`, `layer`, `access`, `motor_vehicle`, `foot`, `area`, `service`, `roundabout`.
- Retain OSM way IDs and node IDs through the whole pipeline (needed for `segment_id` derivation and audit logs).

---

## 4. Network selection (vehicular graph, v1)

**Include** ways whose `highway` value is one of:
`motorway, trunk, primary, secondary, tertiary, unclassified, residential, living_street, motorway_link, trunk_link, primary_link, secondary_link, tertiary_link`

**Include conditionally:**
- `service`: include only if `service` is absent or `alley`; exclude `parking_aisle`, `driveway`, `drive-through`, `emergency_access`.

**Exclude:** all footways, paths, cycleways, steps, tracks, `highway=construction/proposed`, and any way with `area=yes`.

**Access restrictions (R4.1):** exclude ways where `access` ∈ {`private`, `no`} or `motor_vehicle` ∈ {`private`, `no`}, **unless** overridden by a more specific allowing tag. Report the excluded share: if excluded ways exceed 10% of included network length in the study area, surface a data note in the UI and manifest ("gated/private network share: N%"). This matters in Metro Manila (gated subdivisions); the setting `include_private_roads` (default OFF) lets a user opt in, and the manifest records the choice.

---

## 5. Topology and grade separation

- **R5.1 — Build connectivity from shared OSM nodes only.** Two ways are connected iff they share a node. **Never planarize** (never create a node at a mere geometric crossing): OSM already encodes grade separation correctly — a flyover's way does not share nodes with the road beneath it.
- **R5.2 —** Geometric crossings without a shared node are recorded as **unlinks** (point layer, exported per §10). No connection is created there.
- **R5.3 — Endpoint snap repair:** if two way endpoints lie within `snap_tolerance` (Table 2) of each other, are unconnected, and have compatible levels (`layer`/`bridge`/`tunnel` equal or both absent), merge them and log the repair. Never snap across differing levels.
- **R5.4 —** Keep only the largest connected component of the fetched network; log the count and total length of dropped components.

---

### 5.x Induced T-junctions (R5.2)

A **dead-end way endpoint** within `induce_junction_r` of another included
way's interior — on the same vertical level (no `bridge`/`tunnel`/`layer`
mismatch) and with the dangle **aimed at the weld point** (end bearing within
30° of the gap direction; gaps under 2 m exempt from the bearing test) — is
welded in as an induced T-junction: the through way is split at the
projection point and the dangle's endpoint moves there. Rationale: OSM maps
wide roads as centerlines, so side streets digitised to the road *edge* stop
half a carriageway (5–15 m) short of the line they visibly join; R5.1's
shared-node rule then never connects them (Alabang evidence: 595 such
endpoints within 10 m; 131 welded at the default radius with the bearing
guard). The bearing guard is what makes the radius safe in gated-village
contexts: a cul-de-sac running parallel behind a wall points *along* the
outside road, not at it. Crossing-without-node is NEVER welded — that is a
bridge/tunnel and staying unlinked is correct. Every weld is logged
(`R5.2 junction_induced`, gap distance).

## 6. Cleaning ruleset v1

### 6.x Cleanup presets (v1.0.2 — owner ruling 2026-08-21, issue #9)

- **`conservative` (DEFAULT)**: topological honesty only — R6.0 duplicates,
  R5.2 induced T-junctions, R6.4c healing, degree-2 merge, largest
  component. **No** roundabout collapse, twin merge, slip removal, stub
  trimming, or junction consolidation: what OSM drew, made connectable.
  Matches the conservatism of the shipped QGIS Space Syntax Toolkit cleaner.
- **`simplified` (opt-in)**: the full ruleset below, until it is rebuilt on
  continuity strokes + face-artifact collapse (docs/cleanup-corpus-survey.md).
  Field evidence for the default (Filinvest bbox dead-ends): raw OSM 109 —
  simplified+twins 204 — simplified 118 — **conservative 104** (repairs real
  gaps, cuts nothing).

Purpose: OSM road centre lines encode cartographic detail (dual carriageways, roundabouts, slip roads, traffic islands) that corrupts angular analysis. These rules reduce the RCL to the "one line per street space" representation that segment angular analysis assumes. This mirrors established Space Syntax practice (Kolovou, Gil, Karimi, Law & Versluis, SSS11 2017; Space Syntax OpenMapping). Note: depthmapX itself performs almost none of this — in practice it is done as GIS pre-processing; here it is automated. Where a depthmapX-equivalent setting exists it is named in Table 1.

Apply in this order: **6.0 duplicates → 6.1 roundabouts → (6.2 dual carriageways, if enabled) → 6.3 slip roads → 6.4c endpoint healing → 6.4 stubs and micro-segments.**

### 6.0 Duplicate lines (R6.0)

- Two edges joining the **same vertex pair** with near-equal length (difference ≤ `snap_tolerance`) **and coincident midpoints** (within `max(snap_tolerance, 2.0 m)`) are digitisation duplicates: keep the shortest, remove the rest, log each removal. Genuinely distinct parallels between the same junctions — a crescent and its chord, or two divided-road carriageways separated by a median — are kept (updated Build 55).
- In **pedestrian** mode (Build 55), explicitly tagged `footway=sidewalk` / `crossing` / `traffic_island` / `access_aisle` / `link` ways that serve an **excluded** motor street (such as a `foot=no` divided avenue like Orchard Road) and do not duplicate a kept motor street are rescued rather than blindly excluded, keeping both walking promenades and crosswalks connected.
- Mirrors `clean_dupl` in the QGIS Space Syntax Toolkit RCL cleaner (Kolovou / Space Syntax Ltd).

### 6.1 Roundabouts (R6.1)

- Detect: ways with `junction=roundabout` (or `junction=circular`), assembled into closed rings.
- If ring diameter ≤ `roundabout_max_d`: replace the ring with a single node at the ring centroid; reconnect each approach way to that node along its own bearing (approach geometry unchanged). Effect: a road crossing the roundabout "straight over" now has ≈ 0° angular cost, as a driver perceives it.
- If ring diameter > `roundabout_max_d` (large rotundas — e.g. Quezon City's Elliptical Road): **keep the ring as-is** and log it; collapsing a 300 m circle to a point misrepresents real angular movement.

### 6.2 Dual carriageways / twinned streets (R6.2) — **DISABLED BY DEFAULT (v1.0.1)**

**Status (2026-08-21, issue #9):** per-edge twin pairing created dead-ends and
fragments in dual-carriageway districts (field-verified, Filinvest City). The
shipped QGIS Space Syntax Toolkit performs **no** dual-carriageway merge (its
medial-axis collapse is an unimplemented stub), so keeping both carriageways
matches current community tooling. `merge_twins` therefore defaults to
**false**. The planned replacement — pencilled in for a future build — is
**corridor-level merging**: group antiparallel one-way runs into whole
corridors between anchor junctions, collapse each corridor to its medial
axis, re-attach cross streets, under the invariant that cleaning may never
create a new dead-end. The original per-edge rule below remains available
(`merge_twins=true`) for calibration only.

- Detect twin pairs: two ways that (a) are both `oneway=yes` in **opposing** directions, (b) run near-parallel (bearing difference ≤ `twin_max_bearing_diff`) within `twin_max_width` of each other over ≥ `twin_min_overlap` of their shared length, and (c) share `name` or `ref` (or both lack names but share classification).
- Replace each detected pair with a single centreline (midway between the pair), two-way, carrying the higher `highway` class of the pair. Reconnect crossing streets to the merged line.
- The `name`/`ref` condition is load-bearing: it prevents wrongly merging **service roads** that run parallel to a main carriageway (EDSA pattern) or two genuinely separate parallel streets in a fine grid. Service roads remain separate network.
- Store the mapping twin-way → merged line in `twin_mapping.csv` (needed for the v1.1 pedestrian variant, which will keep the twins).

### 6.3 Slip roads (R6.3)

- Candidate: `highway=*_link` ways shorter than `slip_max_len`.
- Remove a candidate iff the two roads it connects are **also directly connected at a junction within `slip_context_r` of the candidate** — i.e. the slip road duplicates a turn that already exists after simplification. Otherwise keep it (it provides a unique connection).

### 6.4c Endpoint healing (R6.4c)

- A **dead-end vertex** within `snap_heal_r` of another vertex is welded to it
  (junctions keep their position; two dead-ends meet at their midpoint). These
  are digitisation gaps — a street drawn 3 m short of the junction it serves.
  Healing runs **before** stub trimming so a healable end is connected, not
  amputated; smaller components are no longer dropped at graph build so gapped
  fragments survive long enough to be healed. Mirrors `snap_endpoints` in the
  QGIS Space Syntax Toolkit. The heal radius is deliberately small (5 m): in
  gated-village contexts a large radius could weld across a wall.

### 6.4 Stubs and micro-segments (R6.4)

- **Stubs:** remove dangling dead-end edges shorter than `stub_max_len`. These are data artifacts (driveway fragments, digitising slivers). **Real culs-de-sac must survive**: anything ≥ `stub_max_len` stays — cul-de-sac streets are analytically meaningful, especially in Metro Manila subdivisions. Iterate until no stub < threshold remains.
- **Junction consolidation:** cluster nodes of degree ≥ 3 lying within `node_consolidate_r` of each other (traffic-island confetti) into a single node at the cluster centroid; re-attach edges, drop resulting zero-length edges.
- **Interstitial nodes:** merge degree-2 nodes, **preserving the polyline geometry** of the merged edge (geometry is needed for angular costs in S5/S6 — do not straighten).

### 6.5 User gates — manual exclusion (R6.6)

OSM access tags under-report real exclusion (guardhouses, resident-only exits —
the Ayala Alabang condition). The user may place **gates**: points that sever
the network at the nearest street position (snap tolerance 50 m; the segment is
split into two disconnected halves at the cut). This is the analytical
equivalent of a depthmapX manual unlink, applied after automatic cleaning and
before segmentation. Every gate is recorded in the audit log (rule `R-GATE`,
with snapped position and affected way ids), counted in the manifest
(`gates_applied`), and exported with the study so reviewers see each manual
intervention. Gates that snap to no street within tolerance are ignored and
logged. Gate placements persist per study and re-runs are deterministic.

### 6.7 Manual corrections (R-EDIT)

The automatic ruleset is never perfect on real OSM data, so the analyst can
correct the cleaned graph directly. Corrections are explicit objects stored
with the study, replayed on every re-run (results stay deterministic), and
each writes an audit-log row:

- **`link` (R-LINK)** — join two network positions with a new edge. Use for a
  junction the data missed or a street that should continue across a gap. If
  a point lands mid-line the target edge is split there. Logged with both
  positions.
- **`unlink` (R-UNLINK)** — at the nearest junction, separate the straightest
  through-pair from the remaining arms: the streets cross without connecting.
  This is depthmapX's unlink, applied to the RCL graph — use it for flyovers
  and underpasses the tags did not record.
- **`extend` (R-EXTEND)** — continue a cut-off street **along its own
  bearing** until it meets the next street, and connect there (the target is
  split at the meeting point). One tap, no kink: unlike `link`, which draws a
  straight line between two tapped points, the street simply carries on the
  way it was heading — the manual counterpart of R5.2 and of momepy's
  `extend_lines`. Travel is capped at `extend_max` (Table 2); if nothing lies
  along that bearing the edit is logged as failed rather than guessing.
- **`straighten` (R-STRAIGHTEN)** — replace a street's interior geometry with
  the straight line between its endpoints, removing a drafting kink OSM drew
  that the ground does not have.

  This is a measurement correction, not tidying. Departure bearings are sampled
  up to 15 m in from each end (§S5), so a false kink within that distance of a
  junction changes the turning cost of every route through it — and turning
  cost is the quantity this method measures. Endpoints are shared vertices and
  are **never moved**: topology is untouched and only the shape between them is
  redrawn.

  **Guard.** The edit is refused when the street genuinely curves. The test is
  the furthest departure of the interior from the straight chord: a drafting
  kink is a small excursion on an otherwise straight line, whereas a real curve
  leaves its chord by a large fraction of its own length. The limit is
  `straighten_max_dev` (Table 2) — 15% of the chord, capped at 10 m — above
  which the edit is logged as failed. Straightening a genuine bend would invent
  geometry rather than repair it, and every roundabout arc and sweeping curve
  sits far outside the limit.

  The audit row records the deviation removed and the turning it changed, so a
  reviewer can see the magnitude of every straightening, not merely that one
  happened.

  **Note the asymmetry with automatic cleaning (§6.4):** interstitial-node
  merging deliberately *preserves* polyline geometry and never straightens,
  because an automatic rule cannot tell a drafting artefact from a real bend.
  Only the analyst may make that judgement, and only explicitly and on the
  record.
- **`gate` (R-GATE)** — sever a street at a point (guardhouse, resident-only
  exit), as §6.5.

**Ordering is load-bearing.** Structural corrections (link/unlink/extend/straighten) apply
BEFORE the largest-connected-component filter, so a manual link can rescue a
fragment the automatic rules stranded — you cannot reconnect what has already
been deleted. Gates apply AFTER it, so an area deliberately cut off (a gated
village severed at its entrance) remains in the model as unreachable network
rather than disappearing as a "smaller component" — which is the whole point
of the gates-on/off comparison.

### 6.6 Audit log (R6.5)

Every applied rule writes one row to `cleaning_log.csv`: `rule_id, osm_way_ids, action, parameter_values, geometry_wkt_before, geometry_wkt_after`.

**Every row also records WHERE it happened.** A log that says *what* changed but
not *where* can be counted and not checked, which for a method whose results
depend on its cleaning is the difference between a claim and evidence. Positions
are carried through to `cleaning_marks.json` (engine and CLI alike) and drawn on
the atlas's cleaned-network page, so a reader can put any rule's action against
the ground. Rules that act on no single point — self-loops absorbed during a
contraction — record none rather than inventing one.

**Unresolved dead ends are reported, not hidden.** The same file lists every
degree-1 vertex left after cleaning. A genuine cul-de-sac and a street the data
simply stopped drawing are indistinguishable to any rule, so the residue is
published for the analyst to judge rather than silently trimmed. Summary counts per rule (N roundabouts collapsed, km of twins merged, N stubs trimmed, N unlinks recorded) are stored in the manifest and shown in the app's "Network cleanup" screen. **No silent removals**: edges absorbed as self-loops during contractions (roundabout rings, median connectors, consolidation casualties) are logged as `internal_edge_dropped` under the rule that caused them, and counted (`internal_edges_dropped`, `internal_length_dropped_m`) in the manifest.

## 8.5 Route tracing and angular depth (R8.5)

The analysis already builds an angular shortest-path tree from every segment —
choice counts how many of those paths run through each street. Tracing one
makes the measure legible instead of abstract, so the engine exposes it:

- **Route (two points):** the least-angle path between them, reported as
  cumulative **turns** (1.0 = one 90° turn), metric length along the route,
  and segment count. Ties are broken by metric distance, matching salalib's
  within-bin ordering. depthmapX gained an equivalent module in v0.9.x
  (`modules/segmentshortestpaths/`), which the rig can validate against.
- **Angular depth (one point):** every segment's angular depth from the tapped
  street — the network coloured by how much turning separates it from there.

Both run on the **same segment graph the analysis used**, after cleaning,
manual corrections and gates, so what is drawn is what was measured. A traced
route is a *potential* least-angle path, not observed behaviour, and the UI
must say so. Three practical uses: explaining choice to non-specialists;
auditing the model (an absurd route means a bad link, unlink or unrepaired
junction); and quantifying gates — the same pair traced with and without a
gate gives "this closure adds N turns and M metres", which is the
gated-exclusion argument in one image.

## 10.x Atlas PDF (R10.2)

A printable atlas accompanies the data bundle: **A4 landscape**, a cover page
carrying the study parameters, provenance and cleanup summary, then **one
full-bleed vector map per measure and radius — all NACH radii in sequence,
then all NAIN** (owner ruling 2026-08-21). Each map page carries its title,
the quantile legend, and the ODbL attribution footer.

Print conventions differ deliberately from the on-screen dark theme: white
ground, context network (beyond the study radius) in pale grey, in-study
segments in the same five-class quantile ramp the app uses, stroke weight
rising with class so the foreground reads at print size. The PDF is pure
vector — no rasterised map — so it scales to any print size, and it is built
in a background isolate (a 30k-segment atlas is ~12 MB and takes seconds; the
UI thread must never pay for it).

## S0 Device guardrails (R0.1)

An analysis must be sized against the device that will run it. Before a study
is fetched, the app estimates the street count from the fetch radius (density
calibrated on Metro Manila: 38,476 links within 4 km) and, after Load, uses
the exact count. Peak memory is estimated from the parts that scale —
per-thread accumulators (radii x segments x 3 doubles), per-thread
shortest-path state (2 states per segment), the segment graph, and the result
payload plus the objects parsed from it — and compared against the device's
real remaining headroom (`os_proc_available_memory` via a platform channel;
1.2 GB assumed when unavailable).

Three verdicts: **ok** (proceed), **tight** (>=55% of headroom or >=12
minutes — warn, state the time, allow "run anyway"), **too large** (>=85% —
refuse, and say what to change: smaller largest radius, fewer radii, or a
device with more memory). The stage-3 traversal re-checks with the exact
count and refuses rather than letting the OS decide. Rationale: a 10 km
radius means a 20 km map — roughly 240k links, eight times a 2 km study —
which exceeded an iPad's budget in the field and lost the run.

### Table 1 — Settings in plain language vs. depthmapX

| App setting (plain language) | depthmapX equivalent | Notes |
|---|---|---|
| Angular precision (fixed: 1024) | Tulip bins = 1024 in segment analysis dialog | Not user-editable in v1 |
| Radius list (400…5000, Rn) | "Radius type: metric", radius list | Same semantics (oracle-defined) |
| Trim dangling ends shorter than X m | "Remove axial stubs less than …%" (segment-map conversion) | depthmapX uses % of line length on axial maps; we use metres on RCL — record both in manifest |
| Crossings without a junction stay disconnected | Unlink (manual, in depthmapX UI) | Automatic here, from OSM levels |
| Place a gate (sever a street by hand) | Unlink (manual, in depthmapX UI) | §6.5; audited as R-GATE |
| Straighten a mis-drawn street | (no equivalent — edit the source geometry) | §6.7; audited as R-STRAIGHTEN |
| Merge twinned carriageways | — (GIS pre-processing practice) | Kolovou et al. 2017 |
| Simplify roundabouts | — (GIS pre-processing practice) | Kolovou et al. 2017 |
| Remove duplicate slip roads | — (GIS pre-processing practice) | Kolovou et al. 2017 |
| Include gated/private roads (off) | — | Manifest-recorded |

### Table 2 — Parameter defaults (v1 — calibrate in validation, then freeze)

| Parameter | Default | Unit | Used in |
|---|---|---|---|
| `preset` | conservative | — | §6.x |
| `induce_junction_r` | 12 | m | R5.2 (30° bearing guard) |
| `extend_max` | 150 | m | R-EXTEND |
| `straighten_max_dev` | min(0.15 x chord, 10) | m | R-STRAIGHTEN |
| `buffer_factor` | 2.0 | × radius | S1 |
| `snap_tolerance` | 0.5 | m | R5.3 |
| `roundabout_max_d` | 80 | m | R6.1 |
| `merge_twins` | false | — | R6.2 (issue #9) |
| `snap_heal_r` | 5 | m | R6.4c |
| `twin_max_width` | 25 | m | R6.2 |
| `twin_max_bearing_diff` | 15 | deg | R6.2 |
| `twin_min_overlap` | 0.6 | fraction | R6.2 |
| `slip_max_len` | 150 | m | R6.3 |
| `slip_context_r` | 100 | m | R6.3 |
| `stub_max_len` | 10 | m | R6.4 |
| `node_consolidate_r` | 12 | m | R6.4 |
| `rn_cap` | 20000 | m | §8.4 |
| `include_private_roads` | false | — | R4.1 |
| `simplify_tolerance_m` | -1.0 (off; 3.0 vehicular / 1.5 pedestrian when on) | m | R7.1 |

Calibration protocol: run the validation areas (§12.3) across a ± range for each parameter; pick values maximising agreement with the reference datasets; freeze as ruleset v1.0 and stamp every manifest.

---

## 7. Segment map construction

- **R7.1 —** **Default (`simplify_tolerance_m = -1.0`, `split_curved_roads = false`):** Each cleaned road edge between junction nodes (degree ≠ 2) remains a single continuous polyline segment; bends along a road do not add internal turn depth, and junction turn angles are measured from the segment's departure bearings at its two ends (R7.2). **Optional per-study setting ("Split curved roads at their bends (depthmapX style)", `split_curved_roads = true`):** Simplify polyline GPS jitter via Ramer–Douglas–Peucker (`simplify_tolerance_m`: 3.0 m vehicular, 1.5 m pedestrian, following Kolovou et al., 2017) and split remaining curve bends into straight two-point segments alongside junction nodes, decomposing curved streets and self-loops into straight segments the way `depthmapX` RCL-to-segment conversion counts them. Recorded in `manifest.json` (`params.simplify_tolerance_m`, `params.split_curved_roads`) and every export. (Note: studies computed in builds 47–50 ran with curve splitting on.)
- **R7.2 —** Inter-segment angular cost at a shared junction: computed from the incidence bearings of the two segment ends meeting at that node, discretised exactly as salalib's tulip-1024 conversion does. Mirror salalib; do not re-derive.
- **R7.3 — `segment_id`:** deterministic — `hash(sorted OSM way ids composing the segment, geometry endpoints [+ midpoint on closed self-loops])`. Disambiguated on hash collision (`_{k}`); stable across runs on the same extract; carried in every output row.

---

## 8. Analysis

### 8.1 Measures (per segment, per radius)

Run tulip-1024 angular segment analysis with metric radii {400, 800, 1200, 1500, 2000, 2500, 3000, 5000, n}, computing per segment:
- **Node Count** `NC_r` — segments reachable within radius r
- **Angular Total Depth** `TD_r` — sum of angular distances to all reachable segments
- **Angular Choice** `CH_r` — betweenness on least-angle paths

All three must numerically match depthmapXcli output columns `T1024 Node Count Rr metric`, `T1024 Total Depth Rr metric`, `T1024 Choice Rr metric` (acceptance in §12.2). Tie-breaking on equal-cost paths, radius inclusion rules, and choice accumulation all follow salalib.

### 8.1a The radius bounds the ROUTE, not the destination (R8.1a)

**This is the single easiest thing to get wrong in angular segment analysis, and getting it wrong is invisible until you compare against depthmapX.**

A metric radius *r* does not mean "find the least-turning route, then keep the
destinations within *r*". It means **"among the routes that never leave *r*,
find the least-turning one"**. The two differ wherever a street is reachable
inside *r* by a turnier way round while the globally straightest route to it is
longer than *r*: depthmapX counts that street, and destination-filtering throws
it away.

The engine must therefore carry a **per-radius coverage bitmask** through a
single traversal, exactly as `salalib/segmmodules/segmtulip.cpp` does:

- **R8.1a.1** — Radii are held ascending with Rn last, one bit per radius. A
  queue entry carries the set of radii its route is still valid for; `uncovered[segment][entry end]`
  carries the set of radii that arrival has not yet been settled for.
- **R8.1a.2** — On stepping from a segment to a neighbour, advance past every
  radius the step would overrun — the test is the running distance to the
  current segment's **far end** plus **half** the neighbour's length, i.e. the
  neighbour's centre — and hand the neighbour only the radii that survive. If
  none survive, do not step.
- **R8.1a.3** — A radius dropped on one route may still be satisfied later by a
  turnier route that stays inside it. That is the whole point: each radius ends
  up with its own tree.
- **R8.1a.4** — The traversal is a **bucket queue** indexed by whole angular
  bins (Dial's algorithm), one bucket per bin, advanced cyclically. Within a
  bucket, entries are ordered by descending metric distance and taken from the
  back, so the metrically shortest route at a given amount of turning settles
  first; among exact distance ties the last discovered settles first.
- **R8.1a.5** — Metric depth is accumulated in **f32**, as salalib holds it, so
  a segment sitting exactly on a radius boundary falls the same way in both.

**Consequence, recorded so nobody re-derives it:** this changes every
finite-radius number relative to a destination-filtered implementation. On the
Alabang network at R1200 the destination-filtered engine reported a node count
lower than depthmapX for 13,390 segments and higher for none — about 9% of
reachable streets missing, mean 883 against 966. Rn is unaffected, so **an Rn
match is not evidence that finite radii are right**; the rig must test at least
one finite radius (§12.2).

**Implementation note (performance):** the coverage mask is also what makes this
affordable — a route valid for six radii is carried once, not six times, and
splits only where a radius boundary cuts it. Rn is one bit in the same mask, not
a separate pass. Origins are independent → parallelise across cores.

### 8.2 Normalisation (per segment, per radius)

```
NACH_r = log(CH_r + 1) / log(TD_r + 3)
NAIN_r = (NC_r + 2)^1.2 / TD_r          (no value where TD_r <= 0)
```
Hillier & Yang, "Normalising least angle choice in Depthmap", *Journal of
Space Syntax* 3(2), 2012, **Appendix 2, p. 191**: equation (2) for NACH and
equation (3) for NAIN. Compute after the raw measures; export both raw and
normalised (§10). Owner's ruling, 24 September 2026 (P31); see "NAIN
provenance" below.

### 8.3 Weighting

Unweighted (no segment-length weighting), matching the 2012 NACH/NAIN definitions and OpenMapping practice.

**Known limitation to state, not hide (Cooper 2015, IJGIS 29(8)):** using one
metric to define locality (a *metric* radius) and another to define shortest
paths (*angular*) is formally inconsistent — "a typical case is the use of
angular shortest paths within a Euclidean buffer", which is exactly this
configuration, and the field's default. Cooper finds the practical effect
minor for unweighted analysis but warns it could matter materially under
weighted analysis — so this caveat becomes load-bearing if segment-length
weighting (§13) is added. Counterweight: Serra & Hillier (2019), CEUS 74,
the nationwide angular-vs-metric comparison.

**Empirical expectations (Sharmin & Kamruzzaman 2018, Transport Reviews 38(4);
meta-analysis, 14 studies / 130 relationships):** pooled correlation with
observed movement is **r ≈ 0.48 for choice and 0.50 for angular integration**
(topological integration 0.12; connectivity and control not significant), with
very high heterogeneity. Single well-surveyed sites do reach R² 0.6–0.8, but
the app must not imply that is typical.

**Automatic-cleaning validity (Abdeldayem et al. 2026, EPB:UACS):** comparing
automated vs hand-refined models across four cities, angular **integration is
robust** (ρ 0.62–0.87 at R400, >0.78 at R1200+) while angular **choice is
fragile at small radii** (ρ 0.51–0.82, worst at R400). This is peer-reviewed
support for the app's automated-pipeline premise **and** the reason to warn
users about NACH at R400 specifically.

NAIN provenance (owner's ruling, 24 September 2026, P31 — **superseding
the ruling of 21 August 2026, issue #3**). The primary source is in hand: an
open copy of Hillier & Yang (JOSS 3(2), 2012) is on CORE
(`core.ac.uk/download/16255392.pdf`). Its Appendix 2 (p. 191) defines
normalised angular total depth as NAtd = ATD / (NC + 2)^1.2 and NAIN as its
reciprocal, **NAIN = (NC + 2)^1.2 / TD** — equation (3). The +2 is on the
**node count**: the paper's guard (p. 192) against the reciprocal of zero
when Depthmap reports NC = −1 for a segment longer than the radius. NACH,
equation (2), is exactly what the engine already computed and is unchanged.

In August the paper could not be found (the JOSS server was offline), and
the spec adopted `NC^1.2/(TD+2)` from shipped community tooling — the QGIS
Space Syntax Toolkit (`DepthmapEngine.py`) and the Space Syntax online
training platform — noting that depthmapX's `docs/howdoi.md` and the paper's
main text give `NC^1.2/TD`. Neither is the appendix formula. On the owner's
Alabang walkable study the difference moves 32% of segments to another colour
class at R400, 9.6% at R800, 4.7% at R1200, 1.7% at R2000 and none at Rn: it
matters exactly at the short radii walkable studies use.

**The three conventions, all exported** (this is now what the code does; the
August text promised a dual export the code never wrote):

| column | formula | source |
|---|---|---|
| `NAIN_Rr` | `(NC + 2)^1.2 / TD` | the paper, Appendix 2, eq. (3) — the app's NAIN from build 41 |
| `NAIN_tk_Rr` | `NC^1.2 / (TD + 2)` | QGIS Space Syntax Toolkit; the training platform; the app's NAIN up to build 40 |
| `NAIN_mt_Rr` | `NC^1.2 / TD` | the paper's main text; depthmapX `docs/howdoi.md` |

The manifest names them (`nain_formula`). **A segment with TD ≤ 0 has no
NAIN** (and no `NAIN_mt`): an empty CSV cell, `null` in GeoJSON. These are
segments that reach nothing at any angular depth, nearly all isolated (NC = 1;
a few NC = 2 straight continuations), and only at short radii — none at R2000
or Rn on the reference cities. `NAIN_tk` keeps its number. The screen, legend
and atlas show `NAIN_Rr` only, and name its formula.

**Existing studies.** A study's `meta.json` carries `nain_formula`; a study
without it was computed with `NC^1.2/(TD+2)`. Every finished study stores NC
and TD per segment and radius, so its NAIN is recomputed from them, with no
engine re-run, the first time it is opened. The stored TD is rounded to six
decimals, but the engine's TD is always a whole number of 1/256 steps (tulip
1024: 513 angular bins, depth scale 256), so it snaps back to the exact
value: measured on four studies, the recomputed NAIN equals a fresh engine run
bit for bit. Add radii brings a study to the paper's formula before it merges,
so a study never holds NAIN made by two formulas.

CH is salalib-convention unweighted choice: both ordered directions, not
halved.

**depthmapX does not compute NACH/NAIN natively** — in practice they are
added as attribute-calculator columns on top of its output. That does **not**
put them beyond validation: they are pure transformations of `T1024 Choice`,
`T1024 Node Count` and `T1024 Total Depth`, so if the rig confirms our NC, TD
and CH against depthmapX, our NACH/NAIN follow deterministically and are
verified **transitively**. The rig (`tools/oracle-rig.py`) does exactly that
for NAIN: it applies the formula our run's manifest declares to depthmapX's
own NC and TD and compares our exported `NAIN_Rr`, empty cells included.

### 8.4 Rn

`Rn` = unrestricted radius over the fetched network, with fetch extent capped at `rn_cap` from the pin (v1). Label outputs honestly: if capped, the column/manifest says `Rn(cap 20km)`. (Urban-footprint boundaries are a v1.1 candidate.)

---

## 9. Edge effects and reporting

- **R9.1 —** Compute over the full fetched (buffered) network; **report and export only** segments whose midpoint lies within the study area. Buffer segments exist in no user-facing output except the exported cleaned network (which is the whole fetched network, flagged `in_study_area` true/false).
- **R9.2 —** The manifest records study radius, fetch radius, and `buffer_factor` so a reviewer can audit edge-effect protection. Reference: Gil (2017) on boundary sensitivity.

---

## 10. Outputs

Per-study bundle (zip), layout:

```
study_<slug>_<date>/
  manifest.json
  README.txt
  networks/  master_network.gpkg, segment_map_vehicular.gpkg,
             segment_map_vehicular.dxf, unlinks.gpkg
  results/   results_vehicular.gpkg, results_vehicular.csv, summary_stats.csv
  audit/     cleaning_log.csv, twin_mapping.csv
```

- **CSV row:** `segment_id, osm_way_ids, graph_variant, length_m, x1, y1, x2, y2`, then per radius: `NC_Rr, TD_Rr, CH_Rr, NACH_Rr, NAIN_Rr, NAIN_tk_Rr, NAIN_mt_Rr` (r ∈ {400…5000, n}; the NAIN conventions in §8.2; an empty NAIN cell is no value).
- **GeoPackage:** same attributes on segment linestring geometry, projected CRS.
- **DXF + unlinks:** the exact cleaned segment map, importable into depthmapX so a reviewer can reproduce the analysis independently.
- **manifest.json:** `format_version, app_version, engine_version, depthmapx_reference_version, pin, study_radius_m, fetch_radius_m, buffer_factor, epsg, osm_source, osm_timestamp, ruleset_version, parameters (all of Table 2), radii, tulip_bins: 1024, weighting: "none", private_roads_included, private_network_share, cleaning_summary, rn_cap_m`.
- **summary_stats.csv:** per radius: mean/max NACH, mean/max NAIN (over the segments that have one), segment count (the figures quoted in cross-city comparisons).
- **Licensing (R10.1):** all exports contain `© OpenStreetMap contributors, ODbL 1.0` attribution (README, manifest, PDF footers, map attribution corner). Exported data bundles are ODbL-licensed derivative databases; state this in README.txt.

---

## 11. Storage (on device)

- One SQLite database per study (geometry as WKB), plus the cached raw OSM extract keyed by tile/extent + timestamp. Reopening a study loads results directly — no refetch, no recompute. Re-running with an added radius reuses the cleaned segment map.
- Schema versioning: `schema_version` in every study DB; migrations forward-only.

---

## 12. Validation and acceptance

### 12.1 The oracle rig

Desktop CI harness: for a given segment map (DXF/GML + unlinks), run depthmapXcli tulip-1024 at all radii, and the new engine on identical input; diff per-segment `NC, TD, CH`. This rig is the definition of correctness. (Staff task; build it before or alongside the engine.)

### 12.2 Engine acceptance (identical input segment map)

- `NC_r`: exact integer match for 100% of segments.
- `TD_r`, `CH_r`: max relative error ≤ 1e-4; Spearman rank correlation = 1.0.
- Any tie-break divergence found → fix engine to match salalib, never relax the tolerance.

### 12.3 Pipeline validation areas

1. **Synthetic fixtures:** regular grid, grid+diagonal, single roundabout, dual-carriageway pair — hand-computed expected topology after cleaning (unit tests for §6).
2. **A GB city area covered by Space Syntax OpenMapping — as a WEAK external plausibility check only.** (Corrected 2026-08-22 after inspecting the dataset.) OpenMapping publishes `choice{2,10,100}km` (+ `…log`, `…rank`), `integration…` and `nodecount…` — there is **no Total Depth column, so NACH cannot be reconstructed from it**, and it carries no NAIN. Its network is derived from **OS Meridian 2** (a discontinued product) and computed with **PST, not depthmapX**; its radii (2/10/100 km) meet our ladder only near 2000 m. The executable comparison is therefore: Spearman(our CH R2000, `choice2kmrank`) and Spearman(our NC R2000, `nodecount2km`) over the same area, reported as *plausibility*, never as validation. Divergence is expected from source vintage, ruleset and engine; investigate only gross disagreement (ρ < 0.6). **The real acceptance test is the depthmapXcli oracle rig (§12.1).** Licence note: OpenMapping is CC BY-SA 4.0 — use it to check, do not redistribute derivatives of it in our bundles.
3. **Metro Manila suburban pin — Ayala Alabang area, Muntinlupa: 14.4059 N, 121.0237 E** (explicitly **not** Intramuros, whose colonial grid is unrepresentative). Full-pipeline smoke test + the data-quality stress case: the pin sits in Metro Manila's largest gated village, so it exercises R4.1 (private/gated network detection and reporting) directly, plus cul-de-sac preservation, service roads, and heavy OSM variance. No numeric oracle exists here; acceptance = cleaning audit review + all engine tests green on the produced segment map.

### 12.4 Performance benchmark protocol

- Same Metro Manila pin, study radius 2 km, fetch per §S1. Record: segment count, per-stage wall time, peak RSS, on (a) a mid-range Android device and (b) a recent iPhone.
- Budget targets (v1): finite radii ≤ 5 min total on mid-range Android; Rn(cap 20 km) ≤ 20 min; peak memory ≤ 1.5 GB. If the spike misses these, escalate before UI work proceeds (options: tighter Rn cap, overnight mode, cloud offload).

### 12.5 Determinism

- Use `f64` throughout the analysis. Same input bundle → bit-identical CSV output on iOS/ARM, Android/ARM, and x86 CI. A cross-platform determinism test is part of CI.

---

## 13. Out of scope for v1 (recorded so nobody "helpfully" adds them)

Pedestrian graph variant (v1.1); automatic-cleaning *overrides* (undoing a twin merge etc. — user gates §6.5 ARE in v1); urban-footprint Rn boundaries; segment-length weighting; axial maps; PDF atlas (v1.1); comparison of two studies; cloud compute.

---

## 14. References

- Hillier & Hanson (1984), *The Social Logic of Space*.
- Hillier & Iida (2005), Network and psychological effects in urban movement. *Proc. COSIT 2005*.
- Turner (2007), From axial to road-centre lines. *EPB 34(3)*.
- Hillier, Yang & Turner (2012), Normalising least angle choice in Depthmap. *JOSS 3(2)*.
- Kolovou, Gil, Karimi, Law & Versluis (2017), Road centre line simplification principles for angular segment analysis. *SSS11*.
- Gil (2017), Street network analysis "edge effects". *EPB 44(5)*.
- depthmapX / salalib source: github.com/SpaceGroupUCL/depthmapX — the oracle (§0.2). Originally UCL Depthmap, Alasdair Turner (© 2000–2010 University College London); open-sourced and maintained as depthmapX by **Tasos Varoudis** (© 2011–), with Petros Koutsolampros and Christian Sailer (depthmapXcli, and the refactor of `salalib`). GPLv3. The traversal in §8.1a is a port of Varoudis-maintained `salalib/segmmodules/segmtulip.cpp`; see §0.3 on what that means for this engine's licence.
- Space Syntax OpenMapping (Great Britain): validation reference (§12.3).
