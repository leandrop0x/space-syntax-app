# Walkable network — step 0 measurement, 20 September 2026

Punchlist P21. Read-only measurement per `docs/pedestrian-network-2026-09-20.md`
step 0. No engine-core or app change beyond a `--variant vehicular|pedestrian`
flag on `ss-cli run` (core/ss-cli only — `core/ss-core/src/analyze.rs` is
0 lines different from `main`). Everything below runs the pedestrian
selection **exactly as it stands today** — none of the six fixes from the
brief's §2 are built yet.

Cities: Venice (45.4371, 12.3326), Barcelona Ciutat Vella (41.3825, 2.1769),
Tokyo Shibuya (35.6595, 139.7005), each fetched fresh with
`ss-cli fetch --radius-m 3000`; plus the app's own live Singapore cache
(`extract.json`, pin 1.30504, 103.8318, `fetch_radius_m` 20000 — copied,
never moved, to `singapore.json` before anything else touched it). All four
`ss-cli run`s below: `--study-m 1200 --radii 400,800`.

**Correction, step 1b (20 Sep): the three fetched cities were measured
blind.** `ss-cli fetch` read Overpass's response into the engine's `Tags`
struct and wrote THAT back to disk, so `venice.json`, `barcelona.json` and
`tokyo.json` carried only **13 tag keys** — the app-fetched `singapore.json`
carries 444. `footway=`, `indoor=`, `motorroad=`, `covered=` and everything
else `Tags` did not yet name were gone from these three files before this
report was ever written, dropped at the moment `fetch` wrote them, not
merely unread later. `ss-cli fetch` is fixed (it now writes every tag
Overpass returns; the loader is unchanged), the three old files are kept as
`*_13tags.json`, and the three cities were re-fetched. **The (a) tables
below for Venice, Barcelona and Tokyo are corrected in place** — the
`footway=sidewalk`/`footway=crossing`/`indoor=yes` rows that were entirely
absent from those tables are the direct effect of the bug, not an absence
of that kind of mapping in those cities. The claim this report originally
drew from their absence — "European OSM mapping practice generally does not
draw sidewalks as separate ways" — is **withdrawn**: it was an artefact of
the fetch tool, not a finding about OSM. The (b)/(c) tables, the squares
counts, and Singapore's own section were unaffected (the selection rules
`ss-cli run` exercised in step 0 read only tags already inside the original
13, and Singapore's own extract was never truncated) and are unchanged.
Full detail: `docs/pedestrian-network-2026-09-20.md` §7,
`docs/walkable-step1-2026-09.md`'s step 1b section.

Two things found while measuring, not asked for in the brief but relevant
to steps 1 and 3:

1. **`manifest.json`'s `graph_variant` field is hardcoded to `"vehicular"`**
   (`export.rs:284`) even on a run with `--variant pedestrian` —
   `parameters.variant` inside the same file correctly says `"pedestrian"`,
   only the top-level label is wrong. Step 3's plan to read
   `meta.json`/`graph_variant` for the results header, atlas and exports
   will read the wrong value until this one line is fixed — flagging now so
   it isn't rediscovered as a step-3 bug. Not touched here: it is
   `core/ss-core`, outside step 0's allowed diff.
2. **"km dropped by the largest-component rule" is not something the engine
   can report today.** `keep_largest_component()` (`graph.rs:289`) returns
   `ncomp - 1` — a count of PIECES (connected components) dropped, not an
   edge count — and the km of what it drops is never computed or logged
   anywhere in the pipeline, unlike every other cleaning rule (twin merges
   log `twin_length_merged_m`, welds log their gap in metres). Getting an
   actual km figure would mean summing edge length inside
   `keep_largest_component` before it drops them — an `core/ss-core`
   change, out of scope for step 0. Reported below as the piece count that
   exists today, not a km figure.
   **Correction, 20 Sep, architect review:** this report first described
   `components_dropped` as an edge count in the table below and in the
   sentence above. It is a PIECE count — `graph.rs:289` returns `ncomp - 1`,
   the number of connected components dropped, however many edges each one
   held. The per-city numbers themselves are unchanged; only the label was
   wrong. See `docs/pedestrian-network-2026-09-20.md` §5 for the
   architect's re-derivation and the one figure it withdrew as a result
   (an edges-stranded percentage that does not exist under the correct
   reading).

---

## Venice (45.4371, 12.3326)

**(a) Raw network by class** — **corrected, step 1b**, re-fetched with tags
intact, `tools/walkable-audit.py venice.json`
(9,372 ways, 31,850 nodes; highway network 367 km — same ways, same nodes,
same km total as the original 13-tag fetch; only the tag-dependent rows
below change):

| km | ways | class |
|---|---|---|
| 190 | 5,193 | PED: independent pedestrian |
| 65 | 614 | AREA polygons (dropped today, both modes) — pedestrian |
| 45 | 1,552 | PED: independent footway |
| 18 | 166 | VEHICULAR network today |
| 13 | 162 | service: parking_aisle (excluded both modes) |
| 9 | 146 | street, access=private/no |
| 6 | 172 | ped way, private/no access |
| 5 | 1,134 | PED: independent steps |
| 4 | 32 | cycleway (foot=designated) |
| 4 | 8 | (of which trunk: foot=untagged) |
| 4 | 2 | (of which trunk: foot=no) |
| 3 | 57 | PED: independent path |
| 3 | 18 | service: driveway (excluded both modes) |
| 3 | 45 | **PED: footway=sidewalk (duplicates the street centreline)** |
| 1 | 30 | **PED: footway=crossing (duplicates the street centreline)** |

The two bold rows did not exist in this report's first version — not
because Venice has none of this mapping, but because `ss-cli fetch` had
already dropped the tag that says so. Venice's own count is small (4 km
combined) next to Barcelona's and Tokyo's below — real, not an artefact of
the fix; Venice's mappers simply draw fewer explicit sidewalks.

**(b) `ss-cli run`, study-m 1200, radii 400/800, engine as it is today:**

| | vehicular | pedestrian |
|---|---|---|
| segments (network / in study) | 109 / 13 | 7,087 / 4,911 |
| network km (buffered / in study) | 14.6 / 0.4 | 195.4 / 130.1 |
| pieces dropped (a PIECE count, not km — see note above) | 4 | 79 |
| junctions induced at induce-r **12 m** (today's default) | 2 | 197 |
| junctions induced at induce-r **3 m** | 0 | 39 |
| private excluded | 44.0% | 6.8% |

Twenty longest induced welds, **pedestrian, induce-r 12 m** (today's
default — the risk case for a phantom canal crossing; owner to eyeball):

| gap (m) | lat | lon |
|---|---|---|
| 12.0 | 45.438270 | 12.319512 |
| 11.9 | 45.434925 | 12.332668 |
| 11.9 | 45.436447 | 12.340957 |
| 11.8 | 45.432366 | 12.324429 |
| 11.7 | 45.429488 | 12.332837 |
| 11.6 | 45.441992 | 12.337839 |
| 11.6 | 45.435848 | 12.346072 |
| 11.5 | 45.445308 | 12.348533 |
| 11.5 | 45.442530 | 12.336023 |
| 11.5 | 45.441711 | 12.335062 |
| 11.5 | 45.438096 | 12.340334 |
| 11.4 | 45.427396 | 12.358293 |
| 11.3 | 45.437708 | 12.327320 |
| 11.3 | 45.438662 | 12.349730 |
| 11.2 | 45.432952 | 12.357005 |
| 11.2 | 45.432475 | 12.320169 |
| 11.2 | 45.434282 | 12.318973 |
| 11.1 | 45.441202 | 12.327235 |
| 11.1 | 45.430432 | 12.355955 |
| 11.0 | 45.425504 | 12.321997 |

At 3 m the longest 20 shrink to a 1.6–3.0 m band (list omitted — none of
these can reach across open water by construction).

**(c) Squares — plain areas vs relations**, direct Overpass `out count`
queries (`way[highway=pedestrian][area=yes]` /
`relation[highway=pedestrian][type=multipolygon]`, `around:3000`, same
pin, `User-Agent` header set): **614 plain areas, 83 relations.** The
614 matches the local extract's own area-polygon count exactly (cross-check
against (a) above); the 83 is new — none of these are in `venice.json`
today, confirming S3's premise.

**What this means.** Venice's historic centre is close to car-free: the
*vehicular* network is 109 segments network-wide and only **13** fall
inside a 1,200 m study radius at this pin — there is barely a vehicular
study here to run at all, which is a genuine finding about the city, not a
bug (the audit table shows only 18 km of `VEHICULAR`-class way in the whole
3 km fetch). The *pedestrian* network is a completely different animal:
4,911 segments in the same study area, 378&times; more — this is the
extreme end of the "expect a dense core to double its segments" warning
step 4's estimator needs to carry. Today's 12 m induce radius produces 197
welds network-wide against 39 at 3 m; the top of that list sits right on a
few named campi and near canal edges by coordinate (45.434–45.442,
12.32–12.35 is the San Marco/Castello canal lattice) — exactly the shape of
weld the brief worried about, and worth the owner's eye on a map before
step 1 lands the 3 m default. 65 km of pedestrian-area squares and 83
relation-squares are still entirely outside both networks today (S2/S3
unbuilt).

---

## Barcelona Ciutat Vella (41.3825, 2.1769)

**(a) Raw network by class** — **corrected, step 1b**, re-fetched with tags
intact, `tools/walkable-audit.py barcelona.json`
(26,016 ways, 75,467 nodes; highway network 1,456 km — same ways/nodes/km
total as the original 13-tag fetch):

| km | ways | class |
|---|---|---|
| **462** | **6,005** | **PED: footway=sidewalk (duplicates the street centreline)** |
| 401 | 4,837 | VEHICULAR network today |
| 150 | 3,891 | PED: independent footway |
| 108 | 483 | AREA polygons (dropped today, both modes) — pedestrian |
| 103 | 1,845 | cycleway (foot=untagged) |
| **57** | **4,767** | **PED: footway=crossing (duplicates the street centreline)** |
| 53 | 969 | PED: independent pedestrian |
| 25 | 223 | street, access=private/no |
| 18 | 444 | service: parking_aisle (excluded both modes) |
| 18 | 105 | (of which trunk: foot=no) |
| 12 | 251 | cycleway (foot=no) |
| 11 | 1,012 | PED: independent steps |
| 10 | 114 | street kept out as "private" only because motor_vehicle=no/private |
| 7 | 97 | PED: independent path |
| 7 | 236 | corridor (indoor) |
| 7 | 186 | ped way, private/no access |
| **4** | **291** | **PED: indoor=yes** |
| 4 | 55 | other: construction |
| 3 | 27 | AREA polygons (dropped today, both modes) — footway |
| 3 | 29 | other: proposed |
| 2 | 48 | service: driveway (excluded both modes) |
| 1 | 6 | PED: independent track |
| 1 | 44 | cycleway (foot=yes) |

The original version of this table had "673 km, 14,909 ways, PED:
independent footway" as its single largest row — the true breakdown is
462 km of that (6,005 of those ways) tagged `footway=sidewalk`, a
duplicate of a street centreline already in the network, plus 57 km of
`footway=crossing`; only 150 km (3,891 ways) is genuinely independent.
Barcelona's core is sidewalk-mapped far more densely than Venice's. This is
the table behind the architect's warning that "Barcelona's 7.4× [segment
ratio, §5 below] ... count[s] drawn sidewalks as independent paths and will
fall" once fix 1 can actually see them — see the corrected step 1 matrix.

**(b) `ss-cli run`, study-m 1200, radii 400/800, engine as it is today:**

| | vehicular | pedestrian |
|---|---|---|
| segments (network / in study) | 4,398 / 953 | 33,510 / 7,088 |
| network km (buffered / in study) | 396.6 / 78.3 | 1,100.2 / 220.8 |
| pieces dropped (a PIECE count, not km) | 34 | 125 |
| junctions induced at induce-r **12 m** (today) | 19 | 417 |
| junctions induced at induce-r **3 m** | 1 | 148 |
| private excluded | 8.2% | 5.0% |

Twenty longest induced welds, **pedestrian, induce-r 12 m**:

| gap (m) | lat | lon |
|---|---|---|
| 12.0 | 41.383723 | 2.171393 |
| 11.9 | 41.369022 | 2.156259 |
| 11.9 | 41.401753 | 2.178027 |
| 11.9 | 41.388552 | 2.166937 |
| 11.9 | 41.376289 | 2.150807 |
| 11.9 | 41.377840 | 2.179736 |
| 11.9 | 41.380856 | 2.182034 |
| 11.9 | 41.402997 | 2.172731 |
| 11.8 | 41.363864 | 2.182780 |
| 11.8 | 41.380770 | 2.182244 |
| 11.8 | 41.369295 | 2.164228 |
| 11.7 | 41.378448 | 2.178630 |
| 11.7 | 41.376583 | 2.148756 |
| 11.7 | 41.382460 | 2.167912 |
| 11.7 | 41.395765 | 2.186017 |
| 11.7 | 41.381381 | 2.183746 |
| 11.7 | 41.389275 | 2.200174 |
| 11.6 | 41.407012 | 2.182519 |
| 11.5 | 41.382694 | 2.172125 |
| 11.5 | 41.402075 | 2.187783 |

**(c) Squares — plain areas vs relations**: **483 plain areas** (matches
the local extract exactly), **136 relations** (Overpass, same 3 km
`around`, User-Agent set). Both counts are higher than the
pedestrian-network brief's own "285 / 84" for "Barcelona's core" — that
figure was almost certainly measured against the actual Ciutat Vella
administrative boundary (about 4.5 km²), while a 3 km-radius circle around
this pin (about 28 km², per the brief's own step-0 instruction) reaches
well into Eixample and El Raval too. Not a contradiction, a wider net.

**What this means.** This is the closest of the three cities to Singapore's
own shape: the corrected table above shows the fix-1 sidewalk/crossing
problem directly rather than as a hunch about a mixed number — 519 of the
original "673 km of independent footway" is `footway=sidewalk` or
`footway=crossing`, a duplicate of a street already in the network, not an
independent lane. (The first version of this paragraph guessed at this
split from the mixed 673 km total; the guess was directionally right, but
that was luck — the tags proving it were not in the file it was reading.)
Today's pedestrian network is already large (7,088 segments in-study, 7.4×
the vehicular count) even before fix 1 removes the duplicated sidewalks and
fix 3 adds the 103 km of `cycleway` currently sitting outside both modes
entirely — the corrected step 1 matrix shows that ratio falling hard once
fix 1 can see what it's supposed to remove. 417 welds at 12 m against 148
at 3 m is the largest drop of any city measured — Barcelona's medieval core
has the tightest, most irregular lane endings of the three.

---

## Tokyo Shibuya (35.6595, 139.7005)

**(a) Raw network by class** — **corrected, step 1b**, re-fetched with tags
intact, `tools/walkable-audit.py tokyo.json`
(15,154 ways, 57,473 nodes; highway network 1,312 km — same ways/nodes/km
total as the original 13-tag fetch):

| km | ways | class |
|---|---|---|
| 849 | 7,600 | VEHICULAR network today |
| **192** | **1,468** | **PED: footway=sidewalk (duplicates the street centreline)** |
| 125 | 2,316 | PED: independent footway |
| 33 | 189 | AREA polygons (dropped today, both modes) — pedestrian |
| **19** | **1,367** | **PED: footway=crossing (duplicates the street centreline)** |
| 19 | 181 | PED: independent pedestrian |
| 18 | 128 | (of which trunk: foot=untagged) |
| 18 | 363 | PED: independent path |
| 15 | 162 | service: driveway (excluded both modes) |
| **9** | **377** | **PED: indoor=yes** |
| 9 | 739 | PED: independent steps |
| 8 | 169 | service: parking_aisle (excluded both modes) |
| 3 | 24 | cycleway (foot=untagged) |
| 3 | 50 | street, access=private/no |
| 3 | 41 | ped way, private/no access |
| 3 | 17 | (of which trunk: foot=no) |
| 2 | 8 | AREA polygons (dropped today, both modes) — footway |
| 2 | 3 | other: proposed |

The original version's "342 km, 5,306 ways, PED: independent footway" splits
into 192 km `footway=sidewalk`, 19 km `footway=crossing` and some of the
newly-visible 9 km `indoor=yes` — only 125 km (2,316 ways) is genuinely
independent. Also newly visible: 236 of the 975 ways this report first
counted as "independent steps" are actually `highway=steps` tagged
`indoor=yes` (mall/station staircases, fix 5's concern — verified directly
against the raw file, not estimated from the table alone).

**(b) `ss-cli run`, study-m 1200, radii 400/800, engine as it is today:**

| | vehicular | pedestrian |
|---|---|---|
| segments (network / in study) | 13,593 / 2,061 | 26,730 / 5,266 |
| network km (buffered / in study) | 846.4 / 129.0 | 1,106.4 / 189.5 |
| pieces dropped (a PIECE count, not km) | 22 | 77 |
| junctions induced at induce-r **12 m** (today) | 83 | 361 |
| junctions induced at induce-r **3 m** | 2 | 94 |
| private excluded | 0.4% | 0.7% |

Twenty longest induced welds, **pedestrian, induce-r 12 m**:

| gap (m) | lat | lon |
|---|---|---|
| 11.9 | 35.658684 | 139.684415 |
| 11.9 | 35.662598 | 139.721195 |
| 11.9 | 35.647259 | 139.680855 |
| 11.8 | 35.652128 | 139.671582 |
| 11.7 | 35.654482 | 139.731708 |
| 11.7 | 35.659335 | 139.681334 |
| 11.6 | 35.660477 | 139.718850 |
| 11.6 | 35.660777 | 139.676118 |
| 11.5 | 35.679076 | 139.704959 |
| 11.5 | 35.668643 | 139.730580 |
| 11.5 | 35.658525 | 139.701656 |
| 11.5 | 35.656914 | 139.732164 |
| 11.5 | 35.666814 | 139.671972 |
| 11.4 | 35.648182 | 139.703233 |
| 11.4 | 35.640183 | 139.694289 |
| 11.3 | 35.657263 | 139.706890 |
| 11.3 | 35.667464 | 139.706691 |
| 11.2 | 35.664719 | 139.698104 |
| 11.2 | 35.673606 | 139.729343 |
| 11.2 | 35.656151 | 139.675946 |

**(c) Squares — plain areas vs relations**: **189 plain areas** (matches
the local extract), **17 relations** (Overpass, 3 km `around`, User-Agent
set). Both far below the brief's earlier "289 / 102" for "Shibuya–Shinjuku"
— that number covers two full wards; a 3 km circle centred on this single
Shibuya pin is a fraction of that area, as expected.

**What this means.** Tokyo is the trunk-road case the brief called out:
849 km of `VEHICULAR`-class way already dominates the raw table, and 18 km
of that is trunk with `foot=None` (untagged) — today's rule (`foot=yes`
required) would have deleted an Aoyama-dori-sized road; fix 2 keeps it.
Unlike Venice and Barcelona, Tokyo's pedestrian network is only 2.55× the
vehicular segment count in-study (5,266 vs 2,061) — the most vehicle-heavy
of the three, consistent with a ward built around wide arterials rather
than a lane grid.

---

## Singapore (1.30504, 103.8318 — the app's own live cache)

`extract.json` copied to `singapore.json` before anything else touched it
(SHA-256 verified identical to the container copy); `fetch_radius_m` 20000
in the file's own header, so the squares count below uses that same radius
for consistency, not the 3000 m used for the other three.

**(a) Raw network by class**, `tools/walkable-audit.py singapore.json`
(267,203 ways, 852,585 nodes; highway network 19,432 km) — this is the
table already published in the pedestrian-network brief; repeated here so
all four cities sit in one document:

| km | ways | class |
|---|---|---|
| 8,364 | 120,483 | VEHICULAR network today |
| 4,522 | 54,509 | PED: independent footway |
| 1,375 | 13,970 | street, access=private/no |
| 1,077 | 23,458 | service: parking_aisle (excluded both modes) |
| 995 | 21,811 | service: driveway (excluded both modes) |
| 799 | 5,407 | cycleway (foot=designated) |
| 419 | 2,258 | PED: footway=sidewalk (duplicates the street centreline) |
| 414 | 1,953 | ped way, private/no access |
| 358 | 3,820 | other: construction |
| 276 | 3,149 | (of which trunk: foot=untagged) |
| 246 | 1,492 | PED: independent path |
| 226 | 733 | PED: independent track |
| 179 | 7,338 | PED: footway=crossing (duplicates the street centreline) |
| 89 | 7,315 | PED: independent steps |
| 69 | 313 | AREA polygons (dropped today, both modes) — pedestrian |
| 36 | 404 | PED: independent pedestrian |
| 32 | 628 | corridor (indoor) |
| 21 | 111 | cycleway (foot=yes) |
| 5 | 143 | PED: indoor=yes |
| 2 | 10 | AREA polygons (dropped today, both modes) — footway |

(remaining minor classes — raceway, bridleway, emergency/drive-through
service — omitted here; see `audit/singapore.txt` for the full table.)

**(b) `ss-cli run`, study-m 1200, radii 400/800, engine as it is today:**

| | vehicular | pedestrian |
|---|---|---|
| segments (network / in study) | 74,655 / 1,067 | 194,805 / 2,504 |
| network km (buffered / in study) | 6,638.1 / 71.0 | 10,017.0 / 123.0 |
| pieces dropped (a PIECE count, not km) | 1,173 | 5,208 |
| junctions induced at induce-r **12 m** (today) | 329 | 4,672 |
| junctions induced at induce-r **3 m** | 9 | 851 |
| private excluded | 14.5% | 12.5% |

The pedestrian network at 12 m induces **4,672** welds across the full
20 km fetch — far more than any other city, because the fetch itself is
much larger (20 km vs 3 km radius); it is not comparable city-for-city to
the other three without normalising by fetch area. Twenty longest, same
rule as the others:

| gap (m) | lat | lon |
|---|---|---|
| 12.0 | 1.288895 | 103.808698 |
| 12.0 | 1.265500 | 103.821496 |
| 12.0 | 1.292118 | 103.844847 |
| 12.0 | 1.301396 | 103.895246 |
| 12.0 | 1.334585 | 103.696657 |
| 12.0 | 1.314508 | 103.667737 |
| 12.0 | 1.345238 | 103.685992 |
| 12.0 | 1.347889 | 103.696159 |
| 12.0 | 1.344866 | 103.701649 |
| 12.0 | 1.343390 | 103.707540 |
| 12.0 | 1.336184 | 103.747916 |
| 12.0 | 1.326877 | 103.845444 |
| 12.0 | 1.317621 | 103.862077 |
| 12.0 | 1.345111 | 103.937095 |
| 12.0 | 1.382607 | 103.690721 |
| 12.0 | 1.377835 | 103.764880 |
| 12.0 | 1.374618 | 103.951386 |
| 12.0 | 1.372318 | 103.934524 |
| 12.0 | 1.402114 | 103.750848 |
| 12.0 | 1.413391 | 103.839945 |

**(c) Squares — plain areas vs relations**: **312 plain areas** (Overpass,
20 km `around`; the local extract's own count is 313 — a 1-way difference
consistent with a live OSM edit between the two queries, not a bug),
**27 relations** (Overpass, 20 km `around`, User-Agent set; this query
alone needed a 300 s server-side timeout and two retries after Overpass's
public rate limiter and a first-attempt timeout — the 20 km radius makes
it the heaviest query in this document).

**What this means.** Singapore is the scale case, not the geometry case:
the island-wide pedestrian network is 194,805 segments end to end — 2.6×
the vehicular count network-wide, but within the 1,200 m study radius at
this pin the ratio is a more modest 2.35× (2,504 vs 1,067), in line with
Tokyo's. The 4,672 welds at 12 m is a raw count over a 20 km fetch, not a
density; per the note above, the honest comparison is km of network, which
the engine does not expose per-rule today.

---

## Segment-count summary (in study area, radii 400/800, today's engine)

| city | vehicular | pedestrian | ratio |
|---|---|---|---|
| Venice | 13 | 4,911 | 378× |
| Barcelona Ciutat Vella | 953 | 7,088 | 7.4× |
| Tokyo Shibuya | 2,061 | 5,266 | 2.55× |
| Singapore (this pin) | 1,067 | 2,504 | 2.35× |

Step 4's estimator factor cannot be a single number: Venice alone spans two
orders of magnitude away from Tokyo's ratio. The brief's "a dense core may
double its segments" undersells the pedestrian-heavy end of this range by
a wide margin.

## Induced-junction weld counts, induce-r 12 m (today) vs 3 m (proposed)

| city | vehicular 12m | vehicular 3m | pedestrian 12m | pedestrian 3m |
|---|---|---|---|---|
| Venice | 2 | 0 | 197 | 39 |
| Barcelona | 19 | 1 | 417 | 148 |
| Tokyo | 83 | 2 | 361 | 94 |
| Singapore | 329 | 9 | 4,672 | 851 |

Every city drops sharply from 12 m to 3 m in both modes — the 12 m default
is doing a great deal of welding work everywhere, not just in Venice, which
is worth the owner knowing before step 1 changes the pedestrian default:
the fix removes real, useful welds along with the phantom canal-crossing
ones, and only the owner's eye on the 20-longest lists above can say which
of today's welds at 12 m are legitimate T-junctions the OSM centreline
practice explains, versus the kind the brief is worried about.

## Squares: plain areas vs relations (Overpass `out count`, User-Agent set)

| city | radius | plain areas | relations |
|---|---|---|---|
| Venice | 3 km | 614 | 83 |
| Barcelona Ciutat Vella | 3 km | 483 | 136 |
| Tokyo Shibuya | 3 km | 189 | 17 |
| Singapore | 20 km | 312 | 27 |

Plain-area counts match each city's own local extract exactly (Singapore
within 1, a live-edit artifact); relation counts cannot be cross-checked
locally because S3 is not built yet — this is the only way to see them
today.
