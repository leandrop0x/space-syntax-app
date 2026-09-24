# Natural boundary (P27) — design document, step 4, 24 September 2026

**ACCEPTED, 24 September 2026** — the architect's review ("Review — step 4" in
`docs/review-round-2026-09-24.md`) accepted it with four corrections, now
folded in (step 4b), and the owner ruled on the four open decisions (§13).
**Implementation: round 42** (the brief's "step 5"; where this document says step 5, read round 42). Build 41 ships without it.

**Branch `round41`. Design only: no code in the project, nothing built,
installed, uploaded or published.** `core/`, `app/` and `pubspec.yaml` are
untouched. Brief: `docs/review-round-2026-09-24.md`, note 9. Written by the
coder window that took over from "SS Coder 41", for the architect's review and
then the owner's.

**What was run to write it.** The architect's three percolation scripts,
unchanged, on the owner's two studies (the control). Then the same scripts on
**both networks** for Paris and Intramuros, built with the existing round-41
`ss-cli` binary (not rebuilt) from the same map for each pair. Then small
measuring scripts of my own, and **a throwaway Rust timing program**. The owner
approved that program in this window: it was compiled in a scratch folder with
two triangulation crates from crates.io, it is not in the repository, and
nothing in the project depends on it. The scripts, the timing program's
source, the intersection files and the logs are kept outside the repository in
`~/dev/ssa-walkable-data/boundary-step4/` so the architect can re-run every
number (§15).

---

## 0. In one page

The owner's design stands: percolation finds the steps, the analyst picks one,
and the pick becomes the study region. Measuring it on his data changed five
details of how to build it. It also changed one claim about what it achieves.

1. **The proposed polygon rule does not work** (§2). The rule was: keep every
   triangle whose three edges are all ≤ d. At Intramuros's own step
   (d = 88 m) it keeps **0.07 km²** of scattered shards. They hold 51% of the
   walled city's streets. The reason is geometric. A block's diagonal is about
   1.4 times its side, so at the very distance where a grid district joins up,
   every block is dropped as a hole.
   **Proposed instead — rule D:** keep a triangle when its three corners are
   in the cluster and its circumcircle has a radius of d or less. This is an
   "alpha shape" whose circle matches the linking distance. It gives one solid
   outline of the walled city (0.34 km²). It still has holes, but only where
   the open space is more than 2d across: parks, cemeteries, rail land, the
   Seine.
2. **The outline is for the eye. The street list is decided by the cluster
   itself** (§6). Rule D's corners are the intersections, so a street running
   along the edge has its midpoint on the line. Clipping by the outline would
   lose 7–11% of the cluster's own streets (Paris, Intramuros). The design
   keeps a street when its intersections belong to the cluster (dead ends
   included). That set
   contains everything the outline contains, give or take 22 streets in
   Paris, and it is one connected piece.
3. **Seed the cluster from the pin's surroundings, not from its single nearest
   intersection** (§3). Without private roads, the Châtelet pin's nearest
   intersection is 121 m away. It is linked to only one other intersection
   until 144 m, then to everything at once: no steps at all. The rule "the
   largest cluster with an intersection within 250 m of the pin" gives the
   architect's steps exactly wherever the nearest-intersection seed works. It
   also recovers real steps where that seed fails. *(Corrected in review:)*
   the seed is **locked** at the first d where that cluster reaches 30
   intersections, then followed, so the offered outlines always nest (§3.1).
4. **Walkable and vehicular give different boundaries, and both are real**
   (§4). On foot, Intramuros does not isolate. At the same distance at which
   its own streets bind, its cluster already takes in Ermita, Rizal Park and
   the Port Area. Paris on foot finds a 1.2 km historic core around Châtelet
   at 55–75 m, while the vehicular network finds a 9 km band at 105–112 m. **The private-roads switch
   moves the steps on both networks.** A boundary therefore belongs to the
   exact network and settings the study analyses, and it is recorded with them.
5. **The edge of the download can be checked exactly** (§10). A cluster is
   exactly what a larger download would give whenever none of its
   intersections lies within d of the edge. I tested this on the owner's own
   Paris intersections, cut to a smaller box. The rule held member for member
   at every distance up to 112 m, and it flagged 113 m, the first distance
   where the result changed.
6. **Cost:** the triangulation takes **36 ms**, and the whole 10–250 m sweep
   **0.36 s**, at 178,767 intersections (§5; Mac mini M4 Pro, one core).
   The real cost is building the cleaned network first. For walkable Paris
   that is **12–13 minutes** (P30).
7. **The crate: `delaunator` 1.1.0, ISC licence** (§5). Its one dependency is
   `robust` 1.2.0 (MIT or Apache-2.0). Both are permissive and compatible with
   GPLv3, so they work whichever way the engine's licence question goes. The
   code goes in its own crate, `ss-boundary`, which ports nothing from
   depthmapX. Rust gives the same steps as the architect's Python: **241 of 241
   distances identical on three datasets**, including a check across two
   different triangulation libraries.

**A claim the numbers qualify, then refined in review** (§4.4). The brief
says a cut at a real break distorts far less than a circle. Per street
analysed, that holds for Intramuros (11% of its streets cross the edge,
against 15% for a circle of the same area) but not for the Paris vehicular
plateau (5.3% against 2.8%). **Per kilometre of edge, the architect found the
natural outline the cleaner cut in both places**: Paris 3.7 severed streets
per km against 12.0 for the circle; Intramuros 6.8 against 9.2. The Paris
plateau severs more in total only because its branching edge is ten times
longer. The break holds; the shape is what costs. Each outline's severed-street
count is shown in the picker (ruled, §13).

**The owner's rulings** (§13): a boundary study computes Rn on either network
when it fits the device; a walkable study's outline is drawn on the walkable
network; the three defaults stand; P27 is built in round 42.

---

## 1. What was measured, and the controls

**Inputs.**

| label | map | how the network was built | intersections |
|---|---|---|---|
| Paris, owner's study | Châtelet study `48.8621_2.3464`, "region cells (30)" plus topped-up cells, 47 × 47 km | the app, build 25, private roads **on** | 178,767 |
| Intramuros, owner's study | Manila study `14.5908_120.9762`, 49 × 43 km | the app, build 25, private roads **on** | 142,932 |
| Paris, region map | the owner's region `r_48.87_2.30`, the copy in `ssa-walkable-data/paris_region`: 30 cells, 48.75–49.00 N × 2.15–2.45 E, 1,276,837 nodes, 344,049 ways (the same counts step 3 reported) | `ss-cli`, vehicular and walkable, private on and off | 65,262 – 141,618 |
| Manila, cells | the published cells on disk (`ss-extracts/cells`, Geofabrik Philippines, 21 Aug): 78 of the 90 cells in 14.35–14.85 N × 120.80–121.25 E (the other 12 are sea), 967,975 nodes, 263,544 ways | `ss-cli`, vehicular and walkable, private on and off | 141,224 – 199,880 |

Three files per study were copied from the owner's app folder into my
scratch folder — the network (`raw_network.json`), `meta.json` and the engine
output (`engine_out.json`) — in two timed copies, with a time limit on each
read. Nothing read his app folder after that.

**"Intersection"** follows the architect's scripts exactly: the start and end
of every segment, rounded to 1e-6°. A point where three or more segment ends
meet is an intersection. Positions use the scripts' flat projection around the
pin (§12 explains why the app should use the engine's UTM instead).

**Controls: the architect's own scripts, unchanged, on the owner's files.
Both reproduce the brief.**
- Intramuros: 5 intersections up to 80 m; **81–88 m → 135, reaching 0.51 km**;
  89–101 m → 311, reaching 1.02 km; the jump at 102 m.
- Paris: 306,084 segments give 178,767 intersections, the nearest 121 m from
  the pin. Up to 98 m → 3; 99–102 m → 149 (0.90 km); 103–104 m → 1,908
  (3.37 km); **105–112 m → 13,706 (8.95 km)**; then 113 m on. Jiang's cut is
  at the mean edge (104 m): 10,390 patches, Châtelet's has **4,880**
  intersections reaching **8.7 km**.

**A second control, for the map build.** On the published Manila cells,
`ss-cli` vehicular with private roads on gives Intramuros's cluster **the same
count at every metre through 102 m** as the owner's study: 59, 120, 188, 311,
then 23,064. So the cells-plus-`ss-cli` route is a fair stand-in for the app's
network, and its walkable twin is a fair comparison.

---

## 2. From a cluster to a polygon

### 2.1 The proposed rule, measured

The brief proposed the union of the triangulation's triangles whose three
edges are all ≤ d. It fails wherever the fabric is a grid.

Picture a square block of side *s*. It has intersections at its corners and
none inside. The triangulation splits it into two triangles with sides *s*,
*s* and *s*√2. The cluster links those corners as soon as d ≥ *s*. The
triangles survive only when d ≥ 1.41 *s*. So at the distance where the district
first joins up, every block is a hole, and the "polygon" is a lattice of thin
shards along the streets.

Four rules, measured on the owner's Intramuros study at 88 m (its step, 135
intersections). "Own streets" means streets with both ends in the cluster (187).

| rule | keeps a triangle when | area | own streets inside |
|---|---|---|---|
| **A** (brief) | all three edges ≤ d | **0.068 km²** | **51%** |
| B | two or more edges ≤ d | 0.152 km² | 67% |
| C | all three corners in the cluster, longest edge ≤ 2d | 0.340 km² | 89% |
| **D** (proposed) | all three corners in the cluster, circumradius ≤ d | **0.338 km²** | **89%** |

The same four on the Paris plateau (Châtelet vehicular, 108 m, 9,032
intersections, 13,428 own streets): A 9.77 km² and 58%; B 15.93 km² and 70%;
C 36.26 km² and 94%; D 35.33 km² and 93%. The Rust timing program computed A
and B independently and got the same triangle counts and areas as the Python
(9,561 triangles and 9.768 km²; 11,680 and 15.927 km²).

![The four rules on Intramuros at 88 m](figures/boundary-polygon-rules-intramuros.png)

### 2.2 Rule D, and why it rather than C

**Rule D in plain words:** the outline covers every place among the cluster's
intersections where you could not fit a circle wider than 2d without touching
one. Each Delaunay triangle's circumcircle is empty of intersections. So a
triangle with circumradius above d marks an open space more than 2d across,
and that is where a hole should be. At Intramuros's step that means gaps over
176 m across. It is the standard "alpha shape", with α tied to the distance
that defined the cluster, so it needs no new parameter.

**C and D measure almost the same.** D is chosen for two reasons.
- **D does not depend on the triangulation's arbitrary choices.** Grid cities
  are full of four intersections on one circle: every rectangular block. The
  library then picks a diagonal arbitrarily. Both triangles share one
  circumcircle, so rule D keeps or drops them together, and the outline comes
  out the same whichever diagonal was picked. Rules A, B and C test edge
  lengths, and the diagonal's length depends on which one was picked. The one
  exception is a group of cocircular points that are only partly in the
  cluster, which is rare.
- **D is a known construction** that a reviewer can check, where "2d" in C is
  a number I chose.

### 2.3 The outline's shape, specified

- **Triangles:** those of the full triangulation of every intersection in the
  download, with all three corners in the chosen cluster and circumradius
  ≤ d.
- **Rings:** the union's boundary is every triangle edge that has a kept
  triangle on one side only. To chain those edges into rings, go to the end
  vertex of an edge and turn through the kept triangles around that vertex
  until the next boundary edge. With the triangulation's half-edge arrays that
  is a short loop. It handles **pinch vertices** correctly: points where two
  parts of the outline touch. Paris at 108 m has 481 of them under rule A. A
  naive "any unused edge" chaining merges rings there, and my first version
  did exactly that, so it is written into the specification.
- **Output:** a GeoJSON MultiPolygon in WGS84, outer rings anticlockwise,
  holes clockwise. It is stored at full resolution (§8). Any simplification is
  for display or sync only, never for membership.
- **A cluster with fewer than three intersections, or with all of them on one
  line,** has no polygon. The picker does not offer it.

---

## 3. Which cluster: the seed, the steps, and which d

### 3.1 The seed

The architect's scripts follow the cluster of **the pin's nearest
intersection**. That fails when the pin sits in a gap of the network, and it
can: the analyst drops a pin on a pedestrian square or a park.

Châtelet, vehicular, private roads **off**, region map: the nearest
intersection is 121 m from the pin and stays in a cluster of 2 at every
distance up to 144 m. Then it joins everything (53,076 intersections). The
picker would have nothing to offer.

**Proposed seed:** at each d, the pin's cluster is **the largest cluster with
any intersection within 250 m of the pin.** Measured:

| case | intersections within 250 m | agrees with the nearest-intersection seed | what the new seed adds |
|---|---|---|---|
| Châtelet vehicular, private on | 20 | at every d from 98 m (the first step) | 109–135 intersections at 85–95 m, a small cluster beside the pin |
| Châtelet vehicular, private off | 17 | only from 145 m | real steps: 127 at 98 m, **531 (1.95 km) at 103 m**, 1,837 (3.67 km) at 110 m, 5,425 (5.9 km) at 115 m, 17,865 (11.9 km) at 125 m |
| Intramuros vehicular, private on | 46 | at every d from 85 m | 52 instead of 5 at 80 m |
| Intramuros walkable, private on | 63 | at every d from 85 m | 401 instead of 5 at 80 m |

**Correction from the review — lock the seed, so the ladder nests.** Taken
afresh at every d, "the largest nearby cluster" can change identity as d
grows. The architect measured it (`tools/architect/percolation/seed_nest.py`):
harmless at Châtelet, where every switch happens below 30 intersections, but
on **walkable Intramuros the pick switches at 73 m between two different
clusters of 227 and 257 intersections** — two offered outlines that do not
contain each other. **The rule, as accepted:** at each d, find the largest
cluster with an intersection within 250 m of the pin; at the **first d where
that cluster reaches 30 intersections** (the step minimum of §3.2), lock onto
it; from then on follow **that** cluster as it grows. A cluster at a larger d
contains itself at a smaller d, so the ladder is nested by construction. Below
the lock nothing is offered (no step has fewer than 30 intersections anyway).
The table above was measured before the lock; step 5 re-measures the ladders
with it.

The 250 m is a stored constant, recorded with the study (`seed_m`) together
with the lock distance. The analyst can always move the pin; the picker says
which intersection seeded each outline.

### 3.2 The steps

Keep the architect's rule, because the proof in step 5 compares against it:
sweep d from 10 to 250 m in 1 m steps; a step is a metre where the cluster's
reach (95th percentile of its intersections' distance from the pin) grows 1.4
times or more and the cluster has at least 30 intersections. Two changes:
- the seed of §3.1;
- the ladder **ends at the first d where the cluster touches the edge of the
  download** (§10). Everything beyond is one entry: "larger than this map —
  fetch more".

This second change fixes something real. On the smaller Paris region map, the
reach rule misses the 113 m step: reach grows 8.87 → 11.80 km, only 1.33
times, because the map's edge caps it. That is exactly the metre the edge
rule flags.

### 3.3 Which d within a step

A step is a range of d, not one value, and the cluster still grows inside it.
At Intramuros it has 59 intersections at 81 m, 120 at 83 m and 135 at 88 m.
**The outline uses the top of the range**: the most the fabric holds before
it merges with the next fabric. At Intramuros, 88 m is the whole walled city,
and that is what the architect's figure labels the step with. The study
records the exact d; an "adjust" slider inside the range is a possible later
refinement, not proposed now.

---

## 4. Walkable against vehicular

### 4.1 The steps

Both networks were built from the same map for each place. "Reach" is the
95th-percentile distance from the pin. Steps come from the architect's rule
with its original seed, except where marked.

**Intramuros**

| network | private roads | steps (d → intersections, reach) |
|---|---|---|
| vehicular (owner's study) | on | ≤80 → 5 · **81–88 → 135, 0.51 km** · 89–101 → 311, 1.02 km · 102 → 23,064, 18.5 km, off the map |
| vehicular (cells) | on | identical to the line above through 102 m |
| vehicular (cells) | off | 81–83 → 72 · **84–88 → 128, 0.51 km** · 89–117 → 343, 1.06 km · **118–122 → 39,853, 14.3 km** · 123+ → everything |
| walkable (cells) | on | ≤80 → 5 · **81–88 → 1,155, 1.35 km** · 89 → 8,968, 7.5 km · 90+ → everything |
| walkable (cells) | off | 81–85 → 476, 0.82 km · 86–88 → 867, 1.31 km · 89 → 8,178, 7.4 km · 90–112 → 38,410, 12.8 km · 113+ |

**Paris, Châtelet** (region map unless marked)

| network | private roads | steps |
|---|---|---|
| vehicular (owner's study) | on | ≤98 → 3 · 99–102 → 149, 0.90 km · 103–104 → 1,908, 3.37 km · **105–112 → 13,706, 8.95 km** · 113+ |
| vehicular | on | identical to within one metre and 21 intersections through 112 m (§10), then the edge of the map |
| vehicular | off | nearest-intersection seed: nothing until 145 m. With the §3.1 seed: 98 → 127 · 103 → 531, 1.95 km · 110 → 1,837, 3.7 km · 115 → 5,425, 5.9 km · 125 → 17,865, 11.9 km |
| walkable | on | ≤49 → 82 · 50–54 → 123, 0.50 km · **55–75 → 1,191, 1.21 km** · 76+ → everything |
| walkable | off | ≤49 → 82 · 50–54 → 123, 0.50 km · **55–76 → 1,508, 1.55 km** · 77–88 → 4,243, 2.95 km · 89+ → everything |

![Intramuros, walkable network](figures/boundary-intramuros-walkable-percolation.png)

![Paris around Châtelet, walkable network](figures/boundary-paris-walkable-percolation.png)

### 4.2 How the steps differ

1. **The walkable network steps at shorter distances.** Paths and footways
   add intersections, so the fabric binds sooner. In Paris the walkable steps
   are at 50–76 m and the vehicular ones at 99–112 m. The first walkable
   plateau (55–75 m, 1.2 km: the historic core around Châtelet and Les Halles,
   mostly on the right bank) is a district. The vehicular plateau (105–112 m,
   9 km) is a sector of the city: a band from the north-west of Paris,
   through the centre, to the southern suburbs beyond the Périphérique, with
   an arm to the east (the clip figure below).
2. **A barrier for cars need not be a barrier on foot.** Intramuros's walls
   and moat isolate it on the vehicular network: 135 intersections, the
   walled city. On the walkable network, at the **same** 81–88 m, its cluster
   already takes in Ermita, Rizal Park and the Port Area, and at 89 m it
   crosses the Pasig into Binondo. The walled city is not a walkable step at
   all. **Why — traced by the architect** (`tools/architect/percolation/
   trace_bridge.py`): **it is the moat, not the wall.** For cars the moat is a
   ring 80–100 m wide with no intersections in it. On foot it is laced with
   garden and moat paths (off Santa Lucia Street, Lawton Road, Magallanes
   Drive and Riverside Drive) whose intersections sit within about 60 m of the
   streets inside, some much closer, so the ring fills in long before 81 m.
   Percolation measures how densely intersections sit, not whether one can
   walk through. **The finding survives the stricter method:** Arcaute et al.
   (2016) define a second percolation that joins two intersections only along
   a real street, at the street's length. Run on the walkable network
   (`net_perc.py`), at 81 m 88 of the cluster's 178 intersections already lie
   outside the walls: the paths through the gates and in the moat gardens make
   the walled city one fabric with its surroundings for a walker. That paper
   ran the method on a roads network, so the published precedent is the
   vehicular reading; the walkable one is new ground.
3. **The private-roads switch moves the steps as much as the network does.**
   With private roads off, Manila's vehicular fabric joins at 118 m instead of
   102 m, because the gated subdivisions (22% of the road length) are the
   fabric's bridges. Châtelet's vehicular cluster loses its seed. Paris's
   walkable 77–88 m step exists only without private paths.

### 4.3 What this settles

**Both networks, each on its own.** A boundary is computed on the exact
network the study will analyse: its variant, private-roads setting and
shadow-footway setting, after the engine's cleaning and the analyst's edits.
It is recorded with them. An outline found on one network is never reused for
the other. The picker states which network and settings drew it.

### 4.4 Is a natural edge cleaner than a circle?

The brief says a cut at a real break distorts far less than a circle. I
counted the streets each edge severs. For the outline: a street with one end
in the cluster and the other at an intersection outside it. For the
comparison: a circle of the **same area** centred on the pin, and the
segments it crosses.

| study region | streets analysed | severed by the outline | same-area circle: severed / inside |
|---|---|---|---|
| Intramuros vehicular, 85 m | 194 | 28 (14%) | 27 / 111 (24%) |
| Intramuros vehicular, 88 m | 224 | 24 (11%) | 22 / 145 (15%) |
| Intramuros vehicular, 95 m (with the fringe) | 313 | 27 (8.6%) | 14 / 182 (7.7%) |
| Paris vehicular, 108 m | 15,032 | **801 (5.3%)** | **259 / 9,294 (2.8%)** |

Per street analysed, the premise holds for the walled city and not for the
Paris plateau. **Per kilometre of edge — the architect's figures,
`tools/architect/percolation/poly_check.py` — the natural outline is the
cleaner cut in both places:**

| study region | severed per km of edge: natural outline | same-area circle |
|---|---|---|
| Intramuros vehicular, 88 m | **6.8** | 9.2 |
| Paris vehicular, 108 m | **3.7** | 12.0 |

The Paris plateau severs more streets in total only because it is a branching
band with ten times the circle's edge: 218 km, holes included, against 21 km.
So the premise holds for the break itself; the shape is what costs. The two
counts per street are not identical measures. One counts
street chains, the other segments, and there are almost no degree-2 nodes
(136 in Paris), so they nearly coincide. Neither count is a measure of
distortion in the analysis itself. **Proposal:** the picker shows each
outline's severed-street count, and the atlas prints it. The analyst sees
which breaks are clean without the app claiming more.

![Intramuros at 88 m: outline and analysed streets](figures/boundary-clip-intramuros.png)

![Châtelet at 108 m: outline and analysed streets](figures/boundary-clip-paris.png)

---

## 5. The triangulation in Rust: crate, licence, cost

### 5.1 Crate, not port: `delaunator` 1.1.0

| | `delaunator` 1.1.0 | `spade` 2.15.1 |
|---|---|---|
| licence (read from the crate as downloaded) | **ISC** | MIT OR Apache-2.0 |
| dependencies | `robust` 1.2.0 (MIT OR Apache-2.0) | `robust`, `hashbrown`, `num-traits`, `smallvec` |
| minimum Rust | 1.87 (this machine: 1.97.1) | — |
| exact geometric predicates | yes (`robust`) | yes (`robust`) |
| 178,767 Paris intersections | **35–38 ms** | 53–55 ms |
| 199,880 Manila walkable | **39–40 ms** | 60–62 ms |
| keeps the input's point numbering | **yes** | no (renumbers on bulk load; I mapped back by position) |
| triangle adjacency | flat half-edge arrays, which the ring walk of §2.3 uses directly | a full graph structure |

**Recommendation: `delaunator` as a dependency, pinned by `Cargo.lock`.** It is
the fastest measured and has one dependency. Its output is the flat
half-edge arrays that both the percolation (edges) and the outline (adjacency)
need. A port would be a derivative work, carrying the same ISC notice, so it would
add maintenance and no independence. `spade` is the fallback if a later step
needs a constrained triangulation, for example one that honours a river line.

### 5.2 Licence, and the open GPL question

`methods-spec.md` §0.3: the analysis code (`analyze.rs`) is a port of GPLv3
depthmapX code. The plan is to release `core/` under GPLv3; an App Store
exception from the rights-holders is still open.

- ISC, MIT and Apache-2.0 can all be combined with GPLv3 code and distributed
  under GPLv3. If `core/` is released under GPLv3 as planned, this dependency
  is fine.
- They carry no copyleft. If the owner ever had to take the analysis code out
  of GPL (for example, if no App Store exception comes), the boundary code
  would add nothing to remove.
- **Keep it separate:** a new crate `core/ss-boundary`, depending on
  `delaunator` and nothing from `ss-core`'s analysis. Its header should say it
  is original work, not a salalib port (depthmapX has no percolation or
  boundary code to port from). `ss-core`'s own dependency list (serde,
  serde_json, rayon) stays as it is.
- **Attribution:** the ISC and MIT texts ask for their notice to travel with
  the software. The app's Credits screen gains `delaunator` (ISC, © its
  authors) and `robust` (MIT). Step 5 copies the exact notices from the
  crates, not from memory.

### 5.3 Cost, measured

Mac mini, Apple M4 Pro, release build, one core. Everything below is
single-threaded.

| step | Paris, owner's study, **178,767** intersections | Manila walkable, **199,880** | Intramuros, owner's study, 142,932 |
|---|---|---|---|
| triangulate (`delaunator`), three runs | 38, 35, 36 ms | 40, 39, 39 ms | 28, 27, 27 ms |
| triangulate (`spade`), three runs | 55, 54, 53 ms | 62, 60, 60 ms | — |
| edges out of the triangulation, sorted by length | 536,275 edges; 41 ms + 13 ms | 599,617 edges; 44 ms + 14 ms | 428,771 edges; 31 ms + 8 ms |
| the whole sweep, 10–250 m by 1 m, count and reach per metre | **0.357 s** | **0.456 s** | — |
| one cluster and two outlines at one d | 7 ms | 6 ms | — |
| for comparison: Python/matplotlib (qhull) triangulation alone | 0.45–0.49 s | 0.70–0.71 s | 0.40–0.42 s |

Peak memory of the timing program was 109 MB, holding both libraries'
triangulations at once, so the app needs less. The sweep recomputes the
cluster from scratch at each of 241 distances. Tracking it incrementally would
be faster, but it is not needed at under half a second.

**Not measured: an iPhone or iPad.** Step 5 measures the same program on a
device. For the boundary itself, even a tenfold slowdown would stay under 5 s.

**The real cost is the network the percolation needs.** It must run on the
**cleaned** network (§7). Building that with `ss-cli` today (wall clock, the
same machine):

| map | vehicular | walkable |
|---|---|---|
| Paris region, 30 cells | 6.8 s (private off), 9.4 s (on) | **734.9 s (off), 769.0 s (on)**, 546–590 MB |
| Manila, 78 cells | 13.7 s (off), 26.8 s (on) | 21.4 s (off), 30.3 s (on) |

On a Paris-scale walkable download, the analyst waits about 12 minutes for
cleaning before the first outline can be drawn. Speeding up cleaning (P30)
becomes part of this feature's usability.

---

## 6. Clipping the network

**Rule.** Treat a street as a chain of segments through nodes where exactly
two segments meet. A street is **in the study** when:
- both of its ends are intersections of the chosen cluster; or
- one end is, and the other is a dead end, or the chain closes on itself.

A street with one end in the cluster and the other at an intersection outside
it **crosses the edge**. It is left out, and counted (§4.4). Then **only the
seed's connected piece is kept**; the rest are dropped and counted in the
report, as the engine's cleaning already does.

**Measured, against clipping by rule D's outline** (a segment in when its
midpoint lies inside the polygon):

| | kept by the street rule | by the outline | both | street rule only | outline only | connected pieces (street rule) |
|---|---|---|---|---|---|---|
| Intramuros, 85 m | 194 | 156 | 156 | 38 | **0** | 1 |
| Intramuros, 88 m | 224 | 192 | 192 | 32 | **0** | — |
| Intramuros, 95 m | 313 | 264 | 264 | 49 | **0** | 1 |
| Paris, 108 m | 15,032 | 13,675 | 13,653 | 1,379 | **22** | 3 (largest 15,026; 6 segments dropped) |

The street rule keeps everything the outline keeps (Paris: all but 22). It
adds the streets along the edge and the dead ends the outline cuts at their
midpoint. The 22 Paris segments inside the outline but outside the rule lie
between two outside intersections and pass over the cluster's area (flyover
and underpass layers are the likely case). They are not analysed, and the
map shows it: analysed streets are coloured, the rest grey.

**Why not cut segments at the outline:** cutting changes segment lengths and
angles, so an analysed street would no longer be a street in the map data.
Whole streets keep the analysis identical in kind to depthmapX's on the same
line set, which the oracle rig can then check.

**Squares (step 3b's relation squares)** are made into segments by the engine
before cleaning, so they are clipped like any street.

---

## 7. Where it runs in the engine

The engine's app interface already works in stages
(`ss-ffi`: `ss_stage_load` → `ss_stage_clean` → `ss_stage_analyze`).
`stage_clean` ends with the cleaned network in the session. `finalize_topology`
has already reduced it to its largest connected piece, and it is the network
`stage_analyze` builds segments from. Two new stages fit between them:

1. **`ss_stage_boundary(opts)`**, in `ss-boundary`: takes the intersections
   from the session's cleaned network (nodes where three or more live edges
   meet), in the engine's UTM metres. Triangulates, sweeps, applies the seed
   and edge rules, and returns the step ladder. For each step it returns d,
   size, reach, severed streets, touches-the-edge, and the rule-D outline in
   WGS84. The session is not changed.
2. **`ss_stage_clip({d, seed_m})`**: recomputes the cluster at d and marks
   every edge outside the §6 rule not alive. Then `stage_analyze` runs as
   today, on what is left. **Nothing is cleaned twice.**

**Engine touch, for step 5's proofs.** The new crate, the two stages, and a
third kind of study area beside the circle and the box: "boundary", where
every analysed segment is in the study, since nothing outside is analysed.
`study_flags` gains that variant, and `analyze.rs` is not touched.
`ss-cli` gains `--boundary-d D --boundary-seed-m 250`, so a boundary study can
be reproduced from the command line and `REPRODUCE.txt` can print the command.
Pin studies and region studies must stay byte-identical, which is the usual
vehicular proof plus the walkable one.

**Step 5 must also check** that "nodes with three or more live edges" in the
cleaned network is the same set as the architect's "segment ends meeting three
or more times" in the exported segments. `segment::build` could in principle
split or join at points the network does not have. Compare the two sets on
the owner's two studies.

---

## 8. The boundary study: identity, storage, sync, transfer

It follows the pattern steps 3 and 3b set for walkable pins (`studyw:`) and
region studies (`studyr:`).

**Id: `boundary_<lat>_<lon>_d<d>`**, the pin to four decimals and d in whole
metres, with `_ped` for walkable. Example: `boundary_14.5908_120.9762_d88`. It
starts with a letter, so it cannot collide with a pin study (`lat_lon`, a
number first) or a region study (`region_…`). Two steps at one pin are two
studies and can coexist. As with pin studies, the private-roads setting is not
in the id; a re-run with other settings replaces the study.

**Stored in the study folder:**
- `meta.json` gains `study_kind: "boundary"` and a `boundary` object: `d_m`;
  `seed_m`; `rules` (`"steps-reach1.4-min30"`, `"alpha-d"`, `"clip-streets"`,
  versioned so a later change is visible); the step's range and its place in
  the ladder ("step 2 of 4"); the cluster's intersection count; a
  **fingerprint** of the member intersections (a hash of their sorted
  coordinates, 12 hex characters like `graph_fp`); the download's box and map
  timestamp; `touches_edge` (always false for a study that ran); and the
  severed-street count.
- `boundary.geojson`: the outline at full resolution.
- `boundary_ladder.json`: the whole ladder as it was offered, with every
  outline simplified, so the Library and atlas can show where this step sits.

**iCloud: a fourth prefix, `studyb:`.** What travels is the recipe, as for
every study today (`cloud_sync.dart`: about 2 KB): the pin, d, `seed_m`, rules,
network variant and settings, radii, name, edits, map timestamp, fingerprint,
**and an outline simplified to at most 128 points** for the Library card on a
device that has not run it yet. The full outline does not travel: Paris's
plateau outline (rule D, 108 m) has 2,226 boundary edges, about 50 KB as
coordinates, and the key-value store holds 1 MB across 1,024 keys for every
study together. **`studyb:` is the fourth prefix**, beside `study:`,
`studyw:` and `studyr:`, which the two native `Runner` files
(`AppDelegate.swift`, `MainFlutterWindow.swift`) already pass. Each gains
`studyb:` in the same filter line. That is round-42 native work, the same
kind steps 3b and 3 did. A build ≤41 never asks for `studyb:`, so it never
reads a boundary study as a pin.

**On the receiving device:** it downloads, cleans and runs the percolation at
the recorded d with the recorded seed, then compares fingerprints. If they
match, it is the same study. If not (the map data changed, or other cells),
it says so in numbers ("this map gives 131 intersections where the original
had 135"). It then offers the ladder again rather than silently running a
different region.

**Transfer (AirDrop zip):** the folder travels whole, including both new files.
Its manifest travels as **`boundary_study.json`**, the same device step 3 used
with `region_study.json`: a build ≤41 finds no `meta.json`, refuses the zip,
and does not misread it.

**Library card:** the outline's shape instead of a circle, and the words
"natural boundary · walkable · d = 88 m · step 2 of 4".

---

## 9. The outline-picking screen

1. **Pin screen:** a choice, *Study area: Circle / Natural boundary*. The
   network choice (vehicular / walkable) and *Include private roads* stay where
   they are. With natural boundary chosen, the radius slider becomes *search
   up to about N km*: how much map to download first. Proposed defaults: 10 km
   vehicular, 5 km walkable. If the pin is inside a downloaded region, that
   region's cells are used first.
2. **Download and clean**, with today's progress screen. Its time estimate
   must include cleaning (§5.3).
3. **The ladder.** Map on the left, or on top on a phone; list beside it.
   - The map shows every offered outline **nested**, coloured by step, as in
     the architect's figures. The selected one is filled and the others are
     lines. Analysed streets are drawn in colour, the rest grey.
   - Each list row gives the d range, the intersections, the area, the
     reach, the severed streets, and the analysis size and time from the
     estimator. The segment count is exact here, after the clip.
   - A small **percolation curve** (reach against d, steps shaded) sits above
     the list. The owner reads these curves; an expert user should see the
     evidence, not only the result.
   - A step too big for the device is shown but disabled, with the reason.
     A step that runs into the download's edge is drawn hatched and labelled
     (§10).
4. **Pick → confirm → run.** The confirmation repeats the network, settings,
   step and d, then runs `stage_clip` and the analysis.
5. **Results** look like any study, with the outline drawn. The legend footnote
   and the atlas footer say *"Natural boundary: street-intersection
   percolation at d = 88 m (step 2 of 4), walkable, private roads included —
   24 streets cross the edge."*

---

## 10. When the chosen outline runs into the edge of the download

**The rule, exact for the percolation.** Suppose none of the cluster's
intersections lies within d of the edge of the downloaded area. Then the
cluster is exactly what any larger download would give. A link to a missing
intersection would need that intersection within d of a member, and every
missing intersection is outside the box.

**Tested.** I took the owner's own Paris intersections (178,767, from the
47 km download) and cut them to the 30-cell region box (77,384 kept). Then I
compared the pin's cluster, member by member, at every d from 95 to 130 m:

| d | cluster, full download | cluster, cut to the box | identical? | nearest member to the box's edge | rule says |
|---|---|---|---|---|---|
| 99 | 145 | 145 | yes | 7,104 m | exact |
| 105 | 5,609 | 5,609 | yes | 2,704 m | exact |
| 112 | 13,706 | 13,706 | yes | 1,980 m | exact |
| **113** | 19,729 | 17,955 | **no** | **2 m** | touches the edge |
| 120 | 73,717 | 41,060 | no | 1 m | touches the edge |

The member sets are identical at every d through 112 m, and they differ at
every d from 113 m. The rule flags exactly the first change.

**One condition for step 5 to check.** The rule assumes that intersections
inside the box are complete. A street cut by the download's edge can remove an
intersection that lies inside the box, if the street's missing piece was its
third arm. So the check also counts as "touching" any member at the inner end
of a street the download cut. Step 5 reads how the cells store streets that
cross a cell border, and adjusts that condition to match.

**What the app does.** The ladder stops at the first step that touches the
edge. That step, and anything larger, is one hatched entry: *"Larger than the
map downloaded — this outline reaches the edge on the north and east. Fetch
more (about N cells, M MB)?"* Fetching adds cells on the touched sides,
re-cleans, and re-runs the percolation. By the rule, steps that did not touch
the edge come out the same, which the app can confirm by fingerprint.

A **region study** may use the same check with the region's box. That is a
natural later extension ("find natural boundaries inside this region"), not
proposed for step 5.

---

## 11. What Rn means inside a boundary

**Rn is the whole analysed system.** Inside a boundary study that is the
clipped network, and nothing else. Two consequences:
- **Rn stops depending on the download.** Today Rn sees the corners of
  whatever box was downloaded (brief note 8). In a boundary study the extent
  is set by the fabric's own break, and it is recorded, so Rn can be
  reproduced: same map, same d, same Rn.
- **Rn is closeness within the natural region**, and it is comparable across
  boundary studies only through the normalisation. NAIN = (NC + 2)^1.2 / TD
  (P31) exists precisely to compare systems of different size, and NC counts
  only the analysed segments. A boundary study's Rn is **not** comparable to a
  circle study's Rn of the same place, and the atlas says which kind a study
  is.

**Finite radii.** A street within R of the outline has its catchment cut by
the edge, as in any bounded study. The owner's design analyses everything
inside and shows no fading. Where the break is real (§4.4 measures how real)
that is the point of the design. **A radius longer than the region repeats
Rn** — and "longer than the region" means longer than the **greatest network
(metric) distance within the clipped network**: the longest shortest path
along its streets between any two of its segments, which the engine computes
on the clipped network. It is not the outline's width, which is shorter
(streets bend and go round blocks). The picker offers only radii below that
distance and says why the others are the same as Rn. *(Corrected in review;
the first version used the outline's width.)*

**Cost and the open ruling.** Rn costs with the square of the network. The
walled-city steps are small (Intramuros 224 segments; Paris walkable 55–75 m,
1,191 intersections), so Rn is trivial there. The brief's Barcelona walkable
measurement, about 11,000 segments, ran 7.1 s with Rn against 4.6 s without.
The Paris vehicular plateau has 15,032 segments. **Ruled by the owner (§13):**
a boundary study computes Rn on either network, walkable included, whenever
the estimator says it fits the device; otherwise Rn is shown as unavailable,
with the reason. The P26 cap (2 km, no Rn) stays for walkable pin and region
studies. The architect's reason, which the owner accepted: Rn was dropped for
walkable studies because a box edge is arbitrary, and a natural edge is
exactly what makes Rn mean something.

---

## 12. The reference, and how step 5 proves Rust equals Python

**The Python, read line by line, as the Rust must reproduce it**
(`percolate_site.py`):
1. Intersections are segment ends rounded to 1e-6° and counted; a point with
   a count of three or more is an intersection. A segment with both ends at
   one point counts twice there.
2. Positions: x = (lon − lon₀) × 111,320 × cos(lat₀) and
   y = (lat − lat₀) × 110,600, in metres, centred on the pin.
3. Triangulate; take every edge once; sort by length.
4. For d = 10, 11, … 250 m: join every edge with length ≤ d; the cluster is
   every point whose root equals the seed's.
5. Reach = the 95th percentile of the cluster's distances **from the pin**
   (not from the seed), using numpy's default linear interpolation, in km.
6. A step is a d with count ≥ 30 and reach ≥ 1.4 × the previous d's reach. A
   band runs from one step to the metre before the next. Its label is the
   band's largest count and reach.

**Why the triangulation library cannot change the steps.** The clusters at d
are the groups of "points within d of each other, chained", and they are
exactly the groups the triangulation's edges ≤ d make, whichever valid
Delaunay triangulation is used, ties included. Take two points p and q with
|pq| ≤ d that are not joined by an edge. The circle with pq as its diameter
must hold a third point r. Otherwise pq would be an edge of every Delaunay
triangulation. That r is closer than |pq| to both p and q, and repeating the
argument chains p to q through shorter links. Measured: `delaunator` and
`spade` gave identical sweeps.

**Done here, in the throwaway program, as a preview of the proof:**

| dataset | distances compared | cluster count differs | largest reach difference |
|---|---|---|---|
| Paris, owner's study (178,767) | 241 | **0** | **0.000000 km** |
| Manila walkable (199,880) | 241 | **0** | **0.000000 km** |
| Intramuros, owner's study (142,932) | 241 | **0** | **0.000000 km** |

**Step 5's proof**, to be written as tests:
- the Rust sweep on these three intersection files, in the architect's
  projection, equals the Python's table at every metre, with the Python's
  output checked in as the expected values;
- then the app's real input: intersections from the cleaned network, in UTM.
  Its steps are compared with the Python fed the **same** UTM points. The flat
  projection above differs from UTM by up to about 0.2% at 10 km north or
  south of the pin (estimated from the geometry, not measured), so a step
  boundary can move by a metre. That is why the app is not checked
  against the brief's numbers directly;
- rule D's outline: its area and ring count against an independent
  computation (for example `shapely`'s union of the same triangles) on
  Intramuros and Paris;
- the clip: segment ids kept, against the §6 script's list;
- pin and region studies byte-identical (the usual proofs).

---

## 13. The owner's rulings, 24 September 2026

*"Ok then yes"* — to the architect's four recommendations
(`docs/review-round-2026-09-24.md`, "OWNER'S RULINGS, 24 Sep — on the step-4
design (P27)"):

1. **Rn:** a boundary study computes Rn on either network, walkable included,
   whenever the estimator says it fits the device; otherwise Rn is shown as
   unavailable, with the reason. The P26 cap (2 km, no Rn) stays for walkable
   pin and region studies (§11).
2. **Which network draws the outline:** a walkable study's outline is drawn on
   the walkable network, each network on its own (§4.3). On foot Intramuros
   has no outline of its own; that is accepted as the finding.
3. **The three defaults stand:** download 10 km vehicular / 5 km walkable
   first (§9); each outline's severed-street count shown in the picker and
   printed on the atlas (§4.4); seed distance 250 m, locked as in §3.1.
4. **Build 41 ships without the P27 implementation.** P27 is built in
   round 42.

Already settled by his earlier design: the outline is the study region;
nothing outside is analysed; no fading inside.

---

## 14. Corrections to the brief

- **The polygon rule it proposes** (all three edges ≤ d) keeps 0.07 km² of
  the walled city's 0.34 km² of street area at its own step (§2). Replaced by
  rule D.
- **"At 102 m all of Metro Manila joins in one step (140,000+ intersections)."**
  At 102 m the cluster has **23,064** intersections, reaching 18.5 km, which
  is off the edge of the map. 140,571 is its size by 250 m. The substance (one
  jump, off the map) stands.
- **Paris's plateau is 105–112 m** by the architect's own step rule; the brief's
  105–110 m was read from the curve by eye. Same plateau.
- **"A cut at a real break distorts far less than a circle"**: per street
  analysed it holds at Intramuros and not on the Paris vehicular plateau; per
  kilometre of edge it holds at both (the architect's figures, §4.4).
- **Intramuros is a vehicular step only.** On foot it merges with Ermita at
  the same distance (§4.2).

---

## 15. What I did, what I did not, and how to re-run it

**Did:** pushed `main` (the architect's review commits, `5ff7e46..5269cc8`);
merged `main` into `round41` (docs and `tools/architect` only, 9 files, no
`core/`, `app/` or `pubspec.yaml`) and pushed it (`0352c93`); ran the existing
`ss-cli` (`core/target/release/ss-cli`, built 17:38 by the previous window,
not rebuilt) eight times; ran the architect's scripts and my own in Python;
compiled and ran the throwaway Rust program in my scratch folder, with the
owner's approval asked for in this window; wrote this document and five
figures.

**Did not:** write or change any project code; touch `core/`, `app/`,
`ios/`, `macos/`, `pubspec.yaml` or `analyze.rs`; build the app or the engine
library; install, upload or publish anything; open the app or drive any GUI;
read the owner's app folder beyond two timed copies of three files per study
(network, meta, engine output).
**No PDF of this document:** `tools/md2pdf.py` has no image support, so the
figures would print as raw lines, and I had no way to look at the result.
**Not measured:** any timing on an iPhone or iPad; rule D in Rust (measured in
Python; A and B in both); the "street cut by the download edge" condition of
§10 against real cells.

**To re-run** (`K=~/dev/ssa-walkable-data/boundary-step4`):
- Assemble a map: `python3 $K/assemble.py <cells dir> S W N E lat lon out.json`.
  Run `ss-cli run --extract out.json --lat … --lon … --study-m 1200 --radii 400
  [--include-private] --variant vehicular|pedestrian --out dir`, then
  `python3 $K/geo2segs.py dir/results_<variant>.geojson segs.json`.
- The architect's steps: `tools/architect/percolation/percolate_site.py`
  on `segs.json`. `$K/percolate_site_net.py` is the same script with the
  network named in its title (the original prints "vehicular" for every run).
- Polygon rules: `$K/polygon_rules.py segs.json lat lon name d zoom out.png`.
  Clip and severed streets: `$K/clip_compare.py segs.json lat lon name d
  [zoom out.png]`. Seeds: `$K/seed_rule.py points.pts 250`. Edge rule:
  `$K/edge_rule.py $K/points/paris_study.pts 48.86207 2.34639
  48.75,2.15,49.0,2.45`.
- Rust against Python: `cargo build --release` in `$K/bench`, then
  `boundary-bench $K/points/<name>.pts <d> rust.tsv`,
  `python3 $K/py_sweep.py $K/points/<name>.pts py.tsv`, and compare the two
  tables. The intersection files are in `$K/points/`. The engine-run logs, with
  time and memory, are in `$K/logs/`.
