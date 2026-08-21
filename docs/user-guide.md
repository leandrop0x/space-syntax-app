# SpaceSyntaxApp — Feature and User Guide

**Build 11 (1.0.0/11).** Written 2026-08-22.

This app runs a full space syntax analysis on your phone: it downloads the
street network around a point, repairs it, computes angular segment analysis
at every radius you choose, and shows you NACH and NAIN over satellite
imagery — with everything it did to the data written down.

---

## 1. The five-minute version

1. **Studies** → *Drop a new pin*.
2. Type coordinates or move the pin; choose your **radii**; tap **Run analysis**.
3. Watch the four stages run. Tap **Inspect / edit** at any point to look at the network.
4. When it finishes, tap **Open results**.
5. Switch between **NACH** and **NAIN**, tap a radius, tap any street for its numbers.
6. Tap the **share** button to export the study bundle.

---

## 2. Setting up a study

**The pin** is your point of interest — results are reported around it.

**Radii** are the ranges of movement you want to analyse. Choosing 400 m asks
"what is the local structure a pedestrian experiences"; 5 km asks "what is the
regional structure a driver experiences". You can select several; each gets its
own map. **Rn** means the whole network, unlimited.

**The rule the app follows:** it downloads a map **twice the size** of your
largest radius. A 2 km analysis needs a 4 km map. This is not waste — without
that buffer, streets near the edge would appear artificially unimportant
because the analysis cannot see past the boundary. (The technical name is the
edge effect.)

**Include gated / private roads** decides whether streets tagged private in
OpenStreetMap are part of the network. In Metro Manila this matters enormously:
in the Alabang area roughly a quarter of the network is tagged private. Off
gives you the public network; on gives you the network as if all gates were
open. Running both and comparing is a legitimate study in itself.

---

## 3. The four stages

The app deliberately shows you its work as four separate steps.

**1. Load network** — fetches the streets. The card tells you how many links,
how many kilometres, and *where the data came from and when*.

**2. Network cleanup** — repairs the data. The card summarises what it did:
T-junctions repaired, ends healed, duplicates removed, your gates applied. Tap
the map's **Inspect / edit** button to see and correct the result (section 5).

**3. Segment analysis** — the long one. It computes, for every street, how many
simplest routes pass through it and how far everything else is in turning. It
shows progress as origins completed, and the map colours in live as it goes.

**4. Normalisation** — turns the raw numbers into NACH and NAIN, which are
comparable between cities and between radii, and writes the export bundle.

Every stage has a **Re-run** button, so you can change something and redo only
what is needed.

---

## 4. Reading the results

**NACH** (normalised angular choice) — *through-movement potential*. High NACH
means many of the simplest routes across the area pass along this street. These
are your main roads, whether or not anyone designated them as such.

**NAIN** (normalised angular integration) — *to-movement potential*. High NAIN
means this street is easy to reach from everywhere else — it is central in the
turning sense, not the distance sense.

**Colours** run blue (low) through green and yellow to red (high), by quantile
within your study area. Red is not "good" — it is "structurally central".

**Radius chips** switch scale. A street can be red at 400 m and blue at 5 km:
locally important, regionally peripheral. Comparing across radii is where the
insight usually is.

**Tap any street** for its name, length, and its value at every radius, plus
its percentile. **The label button** toggles street names. **The satellite
slider** fades imagery in beneath.

> **A caution worth keeping.** Published studies typically find correlations of
> around 0.5 between these measures and observed movement — the famous higher
> figures come from single, intensively surveyed areas. Treat the maps as
> structural insight, not prediction.

---

## 5. The cleanup editor

Tap **Inspect / edit** on the pipeline preview. This is where you check and
correct the network before trusting any numbers.

**Looking around:** pinch to zoom, drag to pan, tap any line for its name,
class and length. The **satellite slider** fades imagery beneath; the **label
button** shows street names.

**Original ↔ Cleaned** (bottom left) flicks between the network as mapped and
the network after cleaning. This is the fastest way to see what the rules did.

**The markers**, once you zoom in:

| Marker | Meaning |
|---|---|
| White dot | A junction — streets genuinely connect here |
| Orange diamond | A dead end |
| Blue circle | An unlink you placed — streets cross without connecting |
| Orange box | A gate you placed — the street is severed here |
| Green line / triangle | A link or extension you added |

**The four correction tools** (right side):

- **Extend** — tap the end of a street that stops short, and it continues *in
  its own direction* until it meets the next street, then connects. Use this
  when a street obviously should carry on. No bend is introduced.
- **Link** — tap two points and they are joined by a new connection. Use when
  you want to connect two specific places, or bridge a gap that does not lie
  straight ahead.
- **Unlink** — tap a crossing that should not connect: a flyover or underpass
  the data recorded as a junction. The two through-streets are separated.
- **Gate** — tap a street to sever it: a guardhouse, a locked exit, a barrier.

Tap an existing marker to remove that correction. Then tap **Apply &
re-clean** — the network is rebuilt with your corrections and the analysis
stages reset, so you review the corrected network before spending minutes
computing on it.

**Your corrections are permanent.** They are saved with the study, replayed
every time it re-runs, and written into the audit log. This is what makes them
defensible: another researcher can see exactly what you changed and why.

---

## 6. Routes and depth

Two tools on the results screen (the branching-arrow and dotted-circle buttons):

**Route** — tap the street you are travelling *from*, then the street you are
travelling *to*. The app draws the **simplest** route: the one with the least
turning, which is what people actually tend to choose, rather than the shortest
in metres. It reports the cost in **turns** (one turn = one right angle), the
distance, and the number of segments.

Three ways to use it:
- **Explaining your maps.** A red street is red because thousands of these
  routes funnel along it. Drawing one makes that concrete for a client,
  a barangay, or a student.
- **Checking the model.** Trace a route through an area you know. If it does
  something absurd — crosses where there is no crossing, ignores an obvious
  street — you have found a data error to fix in the editor.
- **Measuring a gate.** Trace a route, add a gate, trace again. "Closing this
  gate adds 340 m and two turns to journeys between here and here" is a far
  stronger argument than a change in an average.

**Depth** — tap one street and the whole network colours by how far every other
street is from it *in turning*. Blue is a few turns away, red is many. This is
the clearest demonstration of what the analysis measures.

> Traced routes are *potential* least-turning paths, not observed behaviour.
> Say so when you present them.

---

## 7. Gates and exclusion studies

Gates model real-world exclusion that map tags miss: guardhouses,
resident-only exits, walls. Place them in the editor, or in gate mode on the
results screen, then let the analysis re-run.

**Important:** areas cut off by a gate stay on the map as unreachable network
rather than disappearing. That is deliberate — seeing what a closure isolates
*is* the finding.

The natural study: run once with gates, once without, and compare. That is a
measurement of what gating does to the accessibility of a district.

---

## 8. Exporting

The **share** button writes a bundle: results as CSV and GeoJSON, the full
cleaning log, and a manifest recording the parameters, the data source and its
timestamp, the engine version, and every rule applied.

The bundle is the point. Anyone can check what the app did, or redo the
analysis in depthmapX or QGIS. All exports carry OpenStreetMap attribution
under the Open Database License.

---

## 9. Practical notes

- **Keep the screen on** during long analyses. The app holds it awake, but do
  not switch away for long — iOS may still reclaim the memory.
- **Large studies take minutes.** A 30,000-segment network at six radii is
  several minutes of honest computation. The progress display is real.
- **Pre-built map data** covers Metro Manila and, once published, thirteen more
  Philippine regions; elsewhere the app falls back to live OpenStreetMap
  servers, which are slower and sometimes unavailable.
- **Numbers are plausible, not yet validated.** Until the depthmapX checking
  rig runs, treat the values as internally consistent but unverified against
  the reference implementation.
- **Build 11 numbers differ from builds 7–9** — the cleaning rules, the NAIN
  formula and the angular arithmetic all changed for the better. Re-run old
  studies rather than comparing across builds.

---

## 10. Where the methods come from

The **credits screen** (book icon on Studies) lists the research, software and
data this app stands on. The full methods contract is `docs/methods-spec.md`,
which states every rule and threshold and names its source — including the
places where the literature disagrees with itself and we had to choose.
