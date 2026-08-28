# Making an independent engine agree with depthmapX

**How a from-scratch angular segment analysis was brought to exact agreement
with `depthmapXcli`, what was wrong on the way, and the one mistake that is
easy to make and hard to see.**

Leandro Poco · 2026-08-23 · [github.com/leandrop0x/space-syntax-app](https://github.com/leandrop0x/space-syntax-app)

---

## 0. Summary for the impatient

We built an independent angular segment analysis engine (Rust, for a phone app)
and checked it against `depthmapXcli` v0.9.1 on the same segment maps.

**The engine was wrong at every finite radius, and the error was invisible at
Rn.** The cause was a single misreading that we think is the natural one:

> A metric radius *r* does **not** mean "find the least-turning route, then keep
> the destinations within *r*". It means **"among the routes that never leave
> *r*, find the least-turning one."**

On a real 14,656-segment network at R1200 the destination-filtered reading
missed about **9% of reachable streets** — lower node count on 13,390 segments,
higher on none. It moved node count, total depth, choice, and therefore NAIN and
NACH at every finite radius. Rn was completely unaffected, which is why it
survived eleven releases.

After porting depthmapX's traversal faithfully, all three measures match exactly
on the real network at Rn, R1200 and R400, and on four synthetic fixtures at
three radii each. Choice — which had been running about 1.60× high — came right
at the same time, with no change to how choice is counted.

**If you maintain or are writing a segment analysis implementation, the single
most useful thing in this document is §3, and the single most useful test is
"run your rig at a finite radius". An Rn match proves nothing about R400.**

---

## 1. Why this document exists

*SpaceSyntaxApp* is an on-device space syntax application: drop a pin, it fetches
OpenStreetMap road centre lines, cleans them automatically with a full audit
log, runs tulip-1024 angular segment analysis at radii 400 m–5000 m and Rn, and
draws NACH and NAIN over satellite imagery. It is free, and the source is open.

Its engine does not wrap depthmapX. It is an independent implementation, because
it has to run inside an iPhone's memory budget with progress reporting and
resumable checkpoints. But an independent implementation of a published method
is worth nothing to the field until it demonstrably computes the published
method. Numbers that are merely plausible are not citable.

So the project treats **depthmapX/salalib as the numerical oracle**, and holds
itself to exact agreement rather than to correlation. This document is the
record of getting there. It is written to be useful to three audiences at once:
anyone deciding whether to trust this engine's output, anyone building another
one, and anyone who has to review either.

Everything below is reproducible — see §9.

---

## 2. The rig

One command runs both engines over the same segment map and applies a fixed
acceptance test:

```
tools/oracle-run.sh <extract.json> <lat> <lon> <study_m> [radius]
```

It exports our cleaned segment map to DXF, imports that into depthmapX, runs
`SEGMENT -st tulip -stb 1024 -sic -srt metric`, exports both sides to CSV, pairs
segments by geometry, and compares.

**The acceptance bar (methods spec §12.2), which is deliberately unforgiving:**

| measure | requirement |
|---|---|
| Node count | exact integer match, 100% of segments |
| Total depth | max relative error ≤ 1e-4, Spearman = 1.0 |
| Choice | max relative error ≤ 1e-4, Spearman = 1.0 |

A tie-break divergence gets fixed in the engine. It never gets fixed by relaxing
the bar. This matters: at several points during this work the engine sat at
Spearman 0.98 with sensible-looking maps, and 0.98 is comfortably good enough to
publish a paper with and comfortably wrong enough to be a bug.

**Two things had to be reconciled before any comparison meant anything.**

depthmapX's segments are straight lines; ours are polylines that follow the
road. Running the two against each other without reconciling that compares
polyline bearings to chord bearings, and *everything* diverges. Our first
attempt flattened each polyline to its chord — which is the wrong direction: it
destroyed 105 pairs of streets that bow apart (they became coincident and were
deduped) and 30 closed loops (whose chord has zero length). The right move is
the opposite: split our polylines at every bend, so both sides hold identical
straight segments and identical topology. That is what the rig's `--straight`
flag does, and it is rig-only — the app itself analyses the real geometry.

---

## 3. The finding: a metric radius bounds the route, not the destination

### 3.1 The two readings

Ask "what is the node count of this street at R800?" There are two ways to
answer, and they are not the same question.

**Destination-filtered** (what we did): compute the least-turning route to every
street in the network. Keep the ones whose route is shorter than 800 m. Count
them.

**Route-bounded** (what depthmapX does): consider only routes that never exceed
800 m. Among those, find the least-turning route to each street. Count the
streets you can reach at all.

These agree whenever the straightest route to a street is also within *r*. They
disagree whenever **a street is reachable inside *r* only by a turnier way
round** — the straight route to it exists but is too long. depthmapX counts that
street; destination-filtering throws it away.

### 3.2 A four-segment example

This is the fixture that now guards the behaviour
(`analyze.rs::radius_applies_to_the_route_not_the_destination`):

```
                    B1              D
        O ●────────●───┐        ┌───●────────●
      (200m)       │(100m)      │  (200m)
                   └────────────┘
        
        └──────── A1: one street, 1700 m the long way round,
                  joining O at one end and D at the other ─────┘
```

- **O → A1 → D** — one turn (A1 runs dead straight into D), 1,900 m.
- **O → B1 → D** — two turns, 300 m.

At **Rn**, D is one turn from O: the straightest route is round the loop. Both
readings agree.

At **R500**, A1's own centre is already 950 m from O's, so the loop is out of
range. Route-bounded analysis follows the dogleg and finds D at two turns, 300 m
— D is in the catchment. Destination-filtered analysis has only ever computed
*one* route to D, the 1,900 m one, and discards D as out of range.

Node count at R500: **3 the right way, 2 the wrong way.** Total depth differs
correspondingly, and so does every street's choice along both routes.

### 3.3 How much it mattered in the field

Alabang, Metro Manila. 14,656 segments, both engines holding identical segment
maps:

| radius | our node count vs depthmapX |
|---|---|
| Rn | exact on every segment |
| R1200 | **lower on 13,390 segments, higher on 0**; mean 883 against 966 |

About 9% of reachable streets missing, systematically, never in the other
direction. That is the signature of the defect: destination-filtering can only
ever *lose* destinations, never gain them, so the error is one-sided.

### 3.4 Why Rn hid it for eleven releases

At Rn there is no radius, so there is no cut, so the two readings are identical
by construction. The project had a clean Rn match — node count exact, total
depth exact, Spearman 1.000000000 — and reasonably read that as the engine being
right, with only choice outstanding.

**An Rn match carries no information at all about finite radii.** If you take one
thing from this document, take that.

---

## 4. What depthmapX actually does

Plain terms first, then where to look in the source.

### 4.1 Turning is counted in whole bins

Tulip discretisation converts an angle into a whole number of bins, so that
angular depth is an integer and the queue can be a set of buckets rather than a
sorted structure. A square corner is 256 bins; straight through is 0.

### 4.2 The queue is a dial, not a heap

`bins[]` is an array of buckets, one per unit of turning, walked cyclically. You
take work from the current bucket until it is empty, then step to the next and
increment the depth. This is Dial's algorithm, and it works because turn costs
are bounded integers.

The consequence people miss: **within a bucket, order still matters.** Everything
in a bucket is at the same angular depth, and depthmapX keeps each bucket sorted
by metric distance descending and takes from the back — so at equal turning, the
physically shorter route settles first. Among exact distance ties, the last one
discovered settles first.

### 4.3 The coverage mask — the part worth understanding

This is how one traversal serves every radius at once, and it is genuinely
elegant.

Radii are held ascending with Rn last, **one bit per radius**. Two bitmasks do
all the work:

- Every item in the queue carries a **`coverage`** mask: the set of radii its
  route is still valid for.
- Every (street, entry-end) carries an **`uncovered`** mask: the set of radii it
  has not yet been reached for.

When you take an item off the queue, `coverage & uncovered` is what this arrival
still has to say. If that is zero, the arrival is redundant for every radius and
is dropped. Otherwise those radii are recorded and marked covered.

When you step to a neighbour, you walk the radius list upward past **every
radius this step would overrun**, and hand the neighbour only the radii that
survive. If none survive, you do not step.

The effect is that **each radius gets its own frontier and its own tree, while
routes are shared for as long as they are valid for several radii and split only
where a radius boundary cuts them.** A route valid for six radii is carried once,
not six times. That is why adding radii is nearly free, and it is why a radius
dropped on the straight route can still be satisfied later by a turnier route
that stays inside it — which is precisely the behaviour §3 is about.

A detail that will bite you: the distance carried in the queue runs to the
**far end** of the current street, but the radius is tested at the **centre** of
the street you are stepping into. Those differ on any network whose streets are
not all the same length.

### 4.4 A street is two nodes

Every street is entered from one of its two ends, and which end you came in by
determines which end you leave by. depthmapX tracks (street, direction) pairs
throughout, and only collapses to one value per street when it writes results —
taking the shallower of the two arrivals.

### 4.5 Choice is a leaf-walk, not Brandes

depthmapX keeps **one** route to each street. It then walks back from every leaf
of that tree towards the root, adding a running count to each street it passes
and incrementing that count at streets not yet seen on this root's walks. Each
street ends up credited with the number of destinations whose route runs through
it.

Where two routes are equally straight, **one carries the whole journey**. Credit
is not split. (Splitting is arguably the better statistic; it is not what the
field's published numbers mean.)

Choice accumulates across roots and is not cleared between them — everything
else in the audit table is.

### 4.6 Where to look

Everything above is `salalib/segmmodules/segmtulip.cpp`, with `SegmentData` and
its ordering in `salalib/connector.h` and `AnalysisInfo` in
`salalib/axialmap.h`. The traversal is one function. Read it in full before
writing anything; it is shorter than the description.

---

## 5. Five traps

Each of these cost real time, and each looks like something else when it goes
wrong.

### 5.1 "tulip-1024" does not mean 1024 bins

`segmtulip.cpp` does this before using the value:

```cpp
tulip_bins /= 2;  // <- actually use semicircle of tulip bins
tulip_bins += 1;
```

So a tulip-1024 run works in **513** bins. The turn cost is
`floor(x · 513 · 0.5)` = `floor(x · 256.5)` with *x* in right-angle units, and
depth is converted back by dividing by `(513−1)·0.5` = 256.

That in/out asymmetry — 256.5 in, 256 out — looks like a bug and is not; it is
the convention, and reproducing it is mandatory. A square corner costs exactly
256 bins in and reads back as exactly 1.0.

### 5.2 Unweighted segment choice is not halved

salalib keeps both ordered directions and does not divide by two. Its own comment
says "drop the divide by 2 for the new implementation", and Hillier, Yang &
Turner normalise by (n−1)(n−2) rather than (n−1)(n−2)/2. Each unordered pair is
therefore counted twice. If your choice values are exactly half depthmapX's, this
is why.

### 5.3 Far end for distance, centre for the radius

See §4.3. Getting this wrong is invisible on synthetic fixtures with
equal-length segments and shows up only on real networks.

### 5.4 Tie-break order is part of the specification

Three orderings decide which of two equally-straight routes gets credited:
metric distance within a turning level; last-discovered-first among exact
distance ties; and the order a junction's arms are expanded, which in salalib is
ascending segment index because the connections live in a `std::map`.

None of these change node count or total depth. All of them change choice. We
had to match all three.

### 5.5 depthmapX writes total depth = −1 for isolated streets

Not a depth — a sentinel for "this street reaches nothing but itself". Compare
against it naively and you will chase a phantom error. Our engine reports the
real 0 and the rig skips those rows.

### 5.6 Three attempts that made things worse

Recorded so nobody repeats them:

- **One tree node per (street, direction)**, summing both — Spearman fell to
  0.935 and magnitudes inflated ~2.6×. Count over streets.
- **Brandes with sigma path counts**, splitting credit between tied routes —
  gives fractional choice where depthmapX gives integers. Better statistic,
  wrong answer.
- **Flattening polylines to chords** to match depthmapX's geometry — see §2.

---

## 6. What was *not* the problem

We spent real effort on a suspicion that turned out to be false, and it is worth
recording because it is the kind of thing that sounds right.

We believed our angular quantisation, `floor((θ/90) · 256.5) / 256`, differed
from salalib's `floor(angle_units · bins · 0.5)` at non-right angles — and that
every fixture built so far was right-angled, so no test could see it.

It is the same formula. `bins` is 513 after §5.1, so `floor(x · 513 · 0.5)` **is**
`floor(x · 256.5)`. The two expressions were never different. Confirmed against
the source, and then confirmed empirically by real-network runs containing
thousands of oblique junctions passing exactly.

The general lesson: a discrepancy hypothesis you cannot test is worth less than
ten minutes spent reading the source that would settle it.

---

## 7. Precision: your rig will lie to you

Comparing two implementations *exactly* makes the hand-off format part of the
experiment. Three defects in our own rig each made a correct engine look wrong.

**The DXF was written to six decimal places.** depthmapX's `Point2f` is
double-precision, so it was reconstructing our geometry about a micron out.
Harmless — until a street sits within a micron of a radius boundary, or two
routes tie on distance, and then it decides the other way. At R1200 that was one
destination missing from one origin, which cost 51 streets one unit of choice
each. Writing the shortest exactly-round-tripping decimal instead took choice
error from 51 wrong segments to **zero**.

**Segment lengths are held as 32-bit floats** inside salalib's traversal, and
the radius comparison sits on top of that. We now round the same way, so a street
exactly on a boundary falls the same way in both.

**The geometry matcher assumed a decimal precision.** It bucketed on all four
rounded coordinates, so when our exporter got *more* precise it silently lost
2,800 pairs. It now buckets one endpoint on a metre grid and tries both
orientations — necessary because where a street's two ends differ only in the
last micron, the two sides sort them opposite ways and list the same street back
to front.

And our own results CSV was writing street lengths to one decimal place, which
made a 5 cm disagreement appear that did not exist.

---

## 8. Results

**Real network** — Alabang, Metro Manila; 14,656 segments; every segment paired:

| radius | node count | total depth | choice | verdict |
|---|---|---|---|---|
| **Rn** | exact | 9.7e-08 | 5.9e-08 | **ACCEPTED** |
| **R1200** | exact | 6.4e-05 | **0.000e+00** | **ACCEPTED** |
| **R400** | exact | 6.4e-05 | **0.000e+00** | **ACCEPTED** |

Spearman 1.000000000 on every measure at every radius. The residual at Rn is the
precision of depthmapX's own CSV output, not a disagreement.

**Synthetic fixtures** — tee (tree), line, grid, irregular lattice; at Rn, R100
and R250: **12 runs, 36 measures, all ACCEPTED.**

**Choice came right on its own.** It had been ~1.60× high at Rn with Spearman
0.979, and had never passed on any network containing a cycle. Porting the
traversal fixed it with no change to the counting rule — the accumulation had
been correct all along, and was being fed the wrong tree.

**Performance improved.** The traversal does more work — a street can be settled
once per radius — but the accumulation does far less, because salalib rescans
every segment per radius per origin and we keep each radius's reached set as the
traversal fills it.

| network | radii | before | after |
|---|---|---|---|
| 5,137 segments | 9 | 1.1 s | **0.7 s** |
| 14,656 segments | 9 | 7.9 s | **4.6 s** |
| 33,230 segments | 6 | 56.8 s | **36.7 s** |

---

## 9. What this changes for practice

This is the part that matters beyond one codebase.

Comparing our own before-and-after on 2,870 in-study segments — same network,
same cleaning, same radii, only the radius semantics changed:

| | R400 | R800 | R1200 | R2000 | R5000 | Rn |
|---|---|---|---|---|---|---|
| NACH rank correlation | 0.963 | 0.972 | 0.976 | 0.975 | 0.979 | 0.978 |
| NAIN rank correlation | 0.976 | 0.975 | 0.970 | 0.985 | 0.999 | **1.000** |
| **top-10% NACH streets that change** | **19%** | **16%** | **13%** | 9% | 6% | 3% |

Read the last row. The overall pattern is preserved — correlations of 0.96–0.98
would pass any reasonableness check a person could apply by eye. But **about one
street in six moves in or out of the foreground network at pedestrian radii.**

That combination is the dangerous one. The error is far too small to notice and
far too large to ignore: it does not produce a map that looks wrong, it produces
a map that looks right and identifies partly different streets. For work that
ends in "these are the strategically central streets" — which is most applied
space syntax — that is the output.

Two consequences we would offer to the community:

1. **If you maintain a reimplementation, test it at a finite radius.** The
   destination-filtered reading is the natural one to arrive at independently,
   it is easy to write, and it agrees perfectly at Rn.
2. **When reporting validation, say which radii were validated.** "Matches
   depthmapX" without a radius is not a claim about R400.

We make no assertion about any other tool. We are describing a mistake we made,
and why we think it is an easy one to make.

---

## 10. Reproducing this

```
tools/oracle-run.sh <extract.json> <lat> <lon> <study_m> [radius]
```

- Oracle: `depthmapXcli` **v0.9.1** (macos_arm64), sha256
  `070ffa04c923508cd101ff349a56632b8bffc7a4d59ae5ac735cb9e5f48e4704`.
  Pinned, and recorded in every study manifest. depthmapX resumed development in
  2026 after five dormant years, and those releases changed some results — but
  `segmtulip.cpp` is byte-identical between v0.8.0 and v0.9.1, so the tulip
  conventions here are unchanged across the gap.
- Fixtures: `tools/fixtures-{tee,line,grid,irregular}.json`.
  `tools/make-atlas-fixture.sh` builds a real-network fixture from the published
  map cells.
- Engine: `core/ss-core/src/analyze.rs`; the rule is specified independently of
  the code in methods spec **§8.1a**, written so it can be implemented without
  reading salalib.
- Network data: OpenStreetMap contributors, ODbL. Exports are ODbL open data.

**Not yet covered by any fixture:** one-way streets, and networks with
disconnected components larger than a single stub. The real-network comparison
requires `--straight` so both tools hold the same segment definition.

---

## 11. Credit

This engine exists because depthmapX exists and is open.

**Alasdair Turner** wrote UCL Depthmap and the angular segment analysis this
implements (© 2000–2010, University College London). **Tasos Varoudis** took on
a program that had stopped, opened it up, and has maintained it since 2011; he
holds copyright on most of `salalib`, including `segmtulip.cpp` — the file this
traversal is a port of. **Petros Koutsolampros** and **Christian Sailer** built
the modern depthmapX and `depthmapXcli`, which is what our rig runs as its
oracle. **Hillier, Yang & Turner (2012)** define NACH and NAIN.

Every number this app reports is checked against their work. Without it there
would be nothing to check against, and no reason to believe anything we say.

**Licence.** depthmapX is GPLv3. The analysis code here follows it closely
enough that the file says so, so this engine is released under **GPLv3** as
well — the app is free and the source is open, which is the only posture that
makes sense for a tool whose whole claim is that its numbers can be checked.
See methods spec §0.3.
