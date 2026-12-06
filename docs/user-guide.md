# SpaceSyntaxApp — Feature and User Guide

**Build 37, plus the Mac build of 2026-09-18.** Updated 2026-09-18.

This app runs a full space syntax analysis on your phone: it downloads the
street network around a point, repairs it, computes angular segment analysis
at every radius you choose, and shows you NACH and NAIN over satellite
imagery — with everything it did to the data written down.

---

## 1. The five-minute version

1. **Studies** → *Drop a new pin*.
2. Move the pin (or type coordinates); check the **name** the app suggests; choose
   your **radii**; tap **Run analysis**.
3. Watch the four stages run. Tap **Inspect / edit** at any point to look at the network.
4. When it finishes, tap **Open results**.
5. Switch between **NACH** and **NAIN**, tap a radius, tap any street for its numbers.
6. Tap the **share** button for either the **data bundle** or the **printed atlas**.

The **house button** beside every back button takes you straight back to
Studies — even in the middle of an analysis, which keeps running. If a run is
cut short (the app closed, the Mac restarted, iOS ended it), Studies shows it
as **Interrupted** with how far it got, and **Continue** picks it up with one
tap.

Long-press a study to **rename** it, continue it, send it to another device, or
share just its pin.

**The library** shows each study as a small map of its own network over the
satellite photo, two per row, viewing an 800 m radius around the centre of the
analysis.
Use the toggle at the right to switch to a compact list, and the control at the
left to sort by date or name; both choices are remembered. A brand-new install
skips the empty library and takes you straight to dropping your first pin.

---

## 1a. Installing on a Mac

The Mac app isn't on the App Store — it's a notarized download, which means
Apple has checked it and your Mac will open it without a warning, the same as
anything from the App Store.

1. Download the DMG from the latest `mac-NN` release at
   [github.com/leandrop0x/ss-extracts/releases](https://github.com/leandrop0x/ss-extracts/releases).
2. Open it, and drag **SpaceSyntaxApp** into your **Applications** folder.
3. Open it from Applications like any other app.

Every release states which Macs it supports. A build only "universal"
(Apple silicon **and** Intel) once its release notes say so plainly — check
before installing on an Intel Mac.

---

## 2. Setting up a study

**The pin** is your point of interest — results are reported around it.

**The name.** Every study gets a name before anything is computed, so no screen
has to call it by its coordinates. The app suggests one from the map itself —
the two most important named roads within about 600 m of the pin, "Ayala
Avenue · Paseo de Roxas", with the downloaded region in front when the pin is
inside one: "London — Oxford Street · Regent Street". It never asks an
online service where you are; the street names are already in the map.
Type your own and the suggestion stops. If there is no downloaded region
under the pin, the suggestion appears as soon as the map loads, in the
pipeline's header — tap the header to change it. The name follows the study
everywhere: the pipeline and results headers, the Mac's window title, the
atlas cover and pages, exported file names, and the Library. The coordinates
stay beside it: they are what makes a study reproducible.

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

**Split curved roads at their bends (depthmapX style)** is **off by default**.
When it is off, a winding street or crescent between two junctions stays one
continuous street segment — bends along it do not add turn depth on their own,
matching every study computed up to build 46. When you turn it on, the app
smooths minor GPS jitter (3 m on vehicular networks, 1.5 m on walkable
networks) and splits remaining bends into separate straight segments, counting
each bend as a turn the way UCL's `depthmapX` does when converting road
centre-lines to a segment map. Because curves add depth when split, NAIN values
are noticeably lower with this switch on than off — compare like with like. The
choice travels with the pin, shows on the study card and cleanup report, and is
printed in every exported bundle, sheet and PDF atlas. *(Studies computed in
builds 47–50 had curve splitting on.)*

**Before it downloads anything**, the app sizes the study against this device.
It asks iOS how much memory it may actually use, estimates what your segment
count and radii will need, and tells you plainly if the study is tight or too
big. It does not stop you — you know your work better than the estimate does.
If you proceed, the milestone saves below make a large run survivable.

---

## 2a. Which network?

Beside **Include gated / private roads** is a second choice: **Streets for
vehicles** or **Everything walkable**.

**Streets for vehicles** is today's network — the one every study before this
made and the one every older study on your device still holds. It is
carriageways only: footways, paths, squares and steps are left out, the same
as it has always been.

**Everything walkable** analyses the network a pedestrian actually uses:

- **Squares and plazas** are kept as open walking space, not just the streets
  that frame them — a plaza you can cross on foot behaves like one in the
  numbers too. Where OpenStreetMap drew a path into the square, the app joins
  it to the square's own edge; where the square has no drawn entrance, it
  tries to open one from what is nearby. Some squares still cannot be opened —
  a construction site with genuinely no way in, mapping gaps at the edge of
  the download. Those are never silently dropped: the cleaning report names
  each one and says why, and you can join it by hand with the **Link** or
  **Extend** tools (§6) the same as any other gap.
- **Footways and sidewalks.** An untagged footway that runs alongside a kept
  street for most of its length is treated as that street's own sidewalk, not
  an independent path — walking on the sidewalk and walking on the road are
  the same trip, and counting both would double it. This is on by default;
  the switch under **Everything walkable** turns it off if you want every
  drawn line kept as its own path regardless. A footway explicitly labelled a
  sidewalk or a crossing in OpenStreetMap's own tags is excluded the same way,
  labelled or not. Both kinds are counted in the cleaning report (as
  kilometres, not marked on the map — the map mark would need to know exactly
  which street a sidewalk belongs to, which is a later refinement).
- **Islands** are kept when they are large enough to be a real place (at least
  500 m of street) and some street on them comes within reach of the study
  area — Giudecca and San Giorgio Maggiore stay in a Venice study as their own
  pieces, the way a pedestrian actually experiences them: real, but not
  reachable on foot from the mainland. A stray fragment far outside the study,
  or too short to be more than a mapping artefact, is dropped, and the
  cleaning report says how much.
- **Ferries and indoor routes are out.** A ferry has no street to walk, and an
  indoor route (a station concourse, a mall corridor) is a different kind of
  space this app is not modelling yet.
- **Private ways** follow the same switch as the vehicular network — off by
  default, on if you asked for gated and private roads to be included.

**Older studies, and studies on other devices.** A study made before this
feature reads as, and stays, a vehicular study — nothing about it changes
underfoot. A walkable pin syncs to another device only once that device is
running this build or later; an older device simply never sees it, rather
than opening it wrong.

---

## 3. Working anywhere, and on more than one device

**Map regions.** Under **Regions** (the globe on Studies, or ⌘R on a Mac), pick anywhere in the world, choose an area
between 5 and 60 km across, and download it once. Everything inside it then
works offline and instantly, without waiting on OpenStreetMap servers. This is
the right first move before fieldwork in an area with poor signal. The Regions
page lists every area on the device — its map, size and OSM date, the studies
made inside it, and whether a download finished (an interrupted one can be
resumed). Name an area when you download it, or leave the name blank and the
app names it after its most common main road once the first cells arrive
("Oxford Street area"); either way the pencil on its card renames it. **To start a study in a region, tap its map** (or *New study here*):
the pin screen opens framed on the region with the pin at its centre; drag the
map to place the pin — the coordinates fill themselves in. Downloaded regions
are outlined on the pin map, and a line under the coordinates says whether the
pin's map will load offline. A map that only partly overlaps a region uses
whatever cells the region already has and fetches just the rest from the
network — you are never charged for the whole map twice. On a Mac, zoom with
the scroll wheel or the + / − buttons.

**Your pins follow you.** Pins, study settings, names and every correction you
make sync automatically across your own devices through iCloud. Drop a pin on
the phone and it is on the iPad; rename a study anywhere and the name follows.
There is nothing to send and nothing to import.

Results do not travel, and that is deliberate: they run to 25–100 MB per study
and belong to the device that computed them, whereas what describes a study is
about two kilobytes. A study that arrives from another device shows **tap to
run** and opens the pin screen already set up. Syncing only ever adds or
updates — it never deletes, so a mistake on one device cannot wipe work on
another. With iCloud off, the app simply stays local.

**Moving the results themselves.** Long-press any study:

- **Rename** — give it a real name. The coordinates are kept as data, so
  naming a study never loses its position.
- **Send to another device** — the whole study, results included. Survey on the
  phone, write up on the iPad.
- **Share just the pin** — the location and its settings, without the data, so
  someone else can run the same study themselves.

---

## 4. The four stages

The app deliberately shows you its work as four separate steps.

**1. Load network** — fetches the streets. The card tells you how many links,
how many kilometres, and *where the data came from and when*.

**2. Network cleanup** — repairs the data. The card summarises what it did:
T-junctions repaired, ends healed, duplicates removed, your gates applied. Tap
the map's **Inspect / edit** button to see and correct the result (section 6).

**3. Segment analysis** — the long one. It computes, for every street, how many
simplest routes pass through it and how far everything else is in turning. It
shows progress as origins completed, names the sub-step it is on — building the
segment map, running the angular traversal, finalising choice — and the map
colours in live as it goes.

It also **saves as it works** — every few minutes, after every group of radii,
and after every chunk while the app is in the background. The save records
exactly what was computed: which radii, on which network, how far each radius
has got. That is what makes resuming safe:

- **Continue from Studies.** A study whose run was cut short is listed as
  *Interrupted — 32% done, saved 10:53*, and a banner at the top of Studies
  offers **Continue**. One tap: no pin screen, no coordinates, no radii to
  re-enter. The map comes from the study's own copy, kept until it finishes,
  so a study you run meanwhile cannot change the network under it.
- **Stop** (on the Segment analysis card) saves first and then stops. Nothing is
  lost; continue whenever you like.
- **You can leave the screen.** The analysis keeps running; Studies shows it as
  *Running now* with its progress, and tapping it brings the pipeline back.
  One analysis runs at a time — the app says so if you try to start another.
- **If the settings changed**, the saved work is not silently thrown away. Run
  the same pin with different radii and the pin screen warns first ("it is 32%
  done; running with these radii discards it"). If anything else no longer
  matches — a gate or correction changed the network, sampling differs — the
  analysis stops and asks, naming the reason, before discarding a thing.
- **Free memory can differ between attempts** and it does not matter: the app
  plans the radius groups afresh each time, and the result is identical to the
  last digit (the engine's tests prove this on every build).

When the analysis finishes, **Normalisation runs by itself** — the finished
analysis used to live only in memory until you pressed stage 4, and leaving in
between lost it.

**4. Normalisation** — turns the raw numbers into NACH and NAIN, which are
comparable between cities and between radii, and writes the export bundle.

Every stage has a **Re-run** button, so you can change something and redo only
what is needed.

---

## 4a. Getting around

- **Back** is the arrow at the top left of every screen; **Studies** is the house
  beside it, from anywhere, one click.
- **On a Mac** (and an iPad with a keyboard): **Esc** or **⌘[** goes back (Esc in a
  text box just leaves the box), **⌘⇧H** goes to Studies, **⌘R** to Map regions.
  The same are in the **Go** menu.
- **The Mac's window title** says where you are: *Makati CBD — Results*,
  *Makati CBD — Pipeline*, *Map regions*.
- **iPad**: to use another app while a study runs, use Split View or Slide Over —
  the app stays active beside it.

---

## 5. Reading the results

**NACH** (normalised angular choice) — *through-movement potential*. High NACH
means many of the simplest routes across the area pass along this street. These
are your main roads, whether or not anyone designated them as such.

**NAIN** (normalised angular integration) — *to-movement potential*. High NAIN
means this street is easy to reach from everywhere else — it is central in the
turning sense, not the distance sense.

Both come from one paper: Bill Hillier and Tao Yang, *Normalising least angle
choice in Depthmap*, Journal of Space Syntax 3(2), 2012, Appendix 2.
NACH = log(choice + 1) / log(total depth + 3) is its equation 2, and
NAIN = (node count + 2)^1.2 / total depth its equation 3. The legend names
the formula under every NAIN map. A street that reaches nothing at a radius
(it stands alone within it) has no NAIN there, and is left out of the
legend's ranges. Exported tables also carry two other NAIN conventions for
comparison with other tools: `NAIN_tk` (the QGIS Space Syntax Toolkit's
NC^1.2 / (TD + 2), which this app used up to build 40) and `NAIN_mt` (the
paper's main text, NC^1.2 / TD).

**Colours** run the classic spectrum — violet lowest, then indigo, blue, green,
yellow, orange, red highest — in seven classes holding an equal number of
streets each. Red is not "good"; it is "structurally central". The printed atlas
shows the value range each colour covers and how many streets are in it.

**Radius chips** switch scale. A street can be red at 400 m and blue at 5 km:
locally important, regionally peripheral. Comparing across radii is where the
insight usually is.

**Tap any street** for its name, length, and its value at every radius, plus
its percentile. **The label button** toggles street names.

**The satellite slider** fades imagery in beneath — and whatever you set here is
what the printed atlas uses. The map on screen is the preview. Set it where the
darkest streets (violet and indigo) are still readable against the photograph:
how much aerial they can survive depends on what is underneath, so dense roofs
and open ground want different settings and no single value is right everywhere.
The number beside the slider lets you repeat a setting that works. At zero the
atlas prints a clean network map with no imagery at all.

### Frames: the part of the study you want to show

A **frame** is a named view of a study — the area on screen, and the measure,
radius, filter and labels you were looking at. On a Mac or iPad, the
**Frames** row in the sidebar has **+ Frame** to save the current view; on a
phone, *Save this view as a frame* is in the Export menu. The app suggests a
name from the most important roads near the middle of the view.

- **Tap a frame** to fly back to it — on any device, since a frame records the
  area in metres, not a zoom level. The **×** on the current frame leaves it.
- **Hold (or right-click) a frame** to rename it, replace it with the current
  view, change its dimming, or delete it.
- **Dimming**: a frame can dim everything outside its rectangle, or outside the
  circle inside it, so the eye goes where you want it. Dimmed, never removed —
  the context stays readable.
- **The broken circle never moves.** It marks where the numbers are valid —
  within your largest radius of the pin — and a frame is only how you present
  them. A dimmed frame still draws the circle on top, and its legend says
  "values valid within 10 km of the pin".

Frames are saved with the study and travel with *Send to another device*.

### The foreground network

The filter button (funnel icon on the phone; the panel below the satellite
slider on iPad) keeps only the streets at or above a NACH value you choose, and
dims the rest.

The setting that matters is **Every radius** versus **This radius**. *Every
radius* is the default and the more useful one: a street has to clear your
threshold at **all** the radii in the study, so what survives is structure that
holds at every scale rather than an artefact of the radius you happened to be
looking at. That persistent structure is the foreground network — the idea the
app is named after.

Streets below the threshold dim rather than vanish, deliberately: you need the
discarded network as background to read the shape of what is left. Start high
and slide down — the question is what survives a demanding threshold, and the
count beneath the slider tells you how many streets still qualify.

> **A caution worth keeping.** Published studies typically find correlations of
> around 0.5 between these measures and observed movement — the famous higher
> figures come from single, intensively surveyed areas. Treat the maps as
> structural insight, not prediction.

---

## 6. The cleanup editor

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

**The five correction tools** (right side):

- **Extend** — tap the end of a street that stops short, and it continues *in
  its own direction* until it meets the next street, then connects. Use this
  when a street obviously should carry on. No bend is introduced.
- **Link** — tap two points and they are joined by a new connection. Use when
  you want to connect two specific places, or bridge a gap that does not lie
  straight ahead.
- **Unlink** — tap a crossing that should not connect: a flyover or underpass
  the data recorded as a junction. The two through-streets are separated.
- **Gate** — tap a street to sever it: a guardhouse, a locked exit, a barrier.
- **Straighten** — tap a street that OpenStreetMap has drawn with a false kink
  and it becomes the straight line between its own endpoints. This is a
  correctness tool, not tidying. The analysis reads each street's bearing a few
  metres in from its ends, so a kink near a junction adds turning cost to every
  route through it, and turning cost is the whole measurement. If the street
  genuinely curves, the tool refuses and tells you so — flattening a real bend
  would be inventing geometry rather than repairing it.

Tap an existing marker to remove that correction. Then tap **Apply &
re-clean** — the network is rebuilt with your corrections and the analysis
stages reset, so you review the corrected network before spending minutes
computing on it.

**Your corrections are permanent.** They are saved with the study, replayed
every time it re-runs, and written into the audit log. This is what makes them
defensible: another researcher can see exactly what you changed and why.

---

## 7. Routes and depth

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
- **Comparing simplest against shortest.** The app draws the shortest route in
  metres alongside the simplest one. Where the two run together, the structure
  and the geometry agree. Where they diverge sharply, that divergence is itself
  the finding — it usually means turning cost is doing something the map does
  not show. If a divergence looks wrong rather than interesting, check the
  network in the editor: a street drawn with a spurious kink adds turning cost
  and can send the simplest route on a real-looking detour.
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

## 8. Gates and exclusion studies

Gates model real-world exclusion that map tags miss: guardhouses,
resident-only exits, walls. Place them in the editor, or in gate mode on the
results screen, then let the analysis re-run.

**Important:** areas cut off by a gate stay on the map as unreachable network
rather than disappearing. That is deliberate — seeing what a closure isolates
*is* the finding.

The natural study: run once with gates, once without, and compare. That is a
measurement of what gating does to the accessibility of a district.

---

## 8a. Re-running a study

Long-press a study in the Library, or tap the history icon on its results
screen, for **Re-run…**:

- **Add radii** — pick radii the study does not have yet. This is exact and
  costs only the new radii: the engine never recomputes what it already has,
  it just checks the new session analysed the SAME network (a fingerprint,
  not a guess) before adding the new numbers in. Only radii that already fit
  inside the study's own map are offered — a bigger radius needs a bigger
  map, which is what Move pin is for.
- **Remove radii** — drop radii you no longer want. No computation at all,
  just fewer columns.
- **Recompute all** — the whole study again, with today's settings.
- **Move pin** — a new pin for the same kind of study. Choice depends on
  every street in the map, so this is always a full re-run, never a
  shortcut — but the name, radii, private-roads setting, and every gate and
  correction that still falls inside the new map carry over. Anything that
  falls outside is dropped, and the sheet tells you how much. The old study
  stays untouched; the new one remembers where it came from.

---

## 9. Exporting

The **share** button offers two things.

**The data bundle** — results as CSV and GeoJSON, the full cleaning log, and a
manifest recording the parameters, the data source and its timestamp, the
engine version, and every rule applied. The bundle is the point: anyone can
check what the app did, or redo the analysis in depthmapX or QGIS.

**Pictures of a frame** — *Picture of a frame (JPEG or PNG)* in the Export
menu lays one frame out as a page of the atlas: the same title, legend and
value ranges, scale bar, north arrow, attribution and footer, over exactly
the area you framed. Choose this view, a saved frame, or all frames at once;
JPEG (the default) or PNG; 2048, 3000 or 4096 pixels wide (3000 is sharp in a
report; 4096 for a wall). Satellite imagery is fetched at the resolution the
picture needs, so there are no grey squares. On a Mac it saves where you choose
(all frames into one folder); on a phone or iPad it goes to the share sheet. The
file is named after the study, the frame, the measure and radius, and the
width: `Makati_CBD_Ayala_Triangle_NACH_R1200_3000px.jpg`.

**The atlas** — a printed report, *Space Syntax Baseline Analysis*, as a PDF.
Its cleaned-network page uses the same symbols as the cleanup editor — white
dots for junctions, peach diamonds for dead ends, green for repairs and joins,
a blue circle for an unlink, a peach square for a gate — so nothing new has to
be learned to read it. Every symbol is counted in the key. It
opens with two pages that show your work: **Network as mapped**, the streets
exactly as OpenStreetMap holds them, and facing it **Network after cleaning**,
the graph the analysis actually ran on with every correction marked by shape.
For a method whose results depend on the cleaning, those two pages are the
argument — they let a reader judge what you did instead of taking it on trust.
A cover, a method note, then one A4 landscape map per measure and radius: the
NACH sequence first, then NAIN. Every map page carries a faded satellite
underlay, a north arrow, a scale bar, the site pin with its label, a page
number, and the same attribution footer. Where the study is named, its
coordinates and EPSG code appear in the data block rather than being lost.

This is the artefact that goes to a client, a barangay, or a reviewer. The
bundle is for people who will check your work; the atlas is for people who will
read it.

Exported files are named after the study — `study_Makati_CBD_14.5547_121.0244.zip`,
`atlas_Makati_CBD_14.5547_121.0244.pdf` — with the coordinates kept in the name as
the reproducibility key.

**One caution about the bundle.** Its tables (CSV, GeoJSON) are written by the
most recent run on the device. Exporting the bundle of an *older* study used to
package the newest run's tables under the older study's name; the app now
refuses and says so. The atlas and *Send to another device* are unaffected.
Re-run the older study to export its tables.

**Scale bars are in ground metres.** Until September 2026 the atlas's scale
bar was drawn in the map projection's metres, which are stretched away from
the equator: a bar labelled 500 m spanned about 485 m of ground in Manila, 370
m in Chicago and 310 m in London. The bars in every atlas and picture made
since measure the ground. Atlases printed before then: read distances from the
broken circle (always correct) rather than the bar.

All exports carry OpenStreetMap attribution under the Open Database License.

---

## 10. Practical notes

- **Keep the screen on** during long analyses on a phone. The app holds it
  awake, but do not switch away for long — iOS may still reclaim the memory. If
  it does, Studies shows the run as interrupted and **Continue** resumes it. For
  metropolitan studies, run them on the Mac and send the finished study to the
  phone: it opens there without recomputing.
- **Large studies take minutes.** A 30,000-segment network at six radii is
  several minutes of honest computation. The progress display is real.
- **Download a region before fieldwork.** Anywhere in the world, once, and the
  area then works offline. Pre-built cells now cover all fourteen Philippine
  regions — Metro Manila, Metro Cebu, Metro Davao, Legazpi, Naga, Puerto
  Princesa, Dumaguete, Tuguegarao, Subic–Olongapo, Clark–Angeles and the rest —
  so those areas set up instantly. Elsewhere, without a downloaded region, the
  app falls back to live OpenStreetMap servers, which are slower and sometimes
  unavailable.
- **The projection follows your pin.** The app picks the correct UTM zone from
  where you are, so distances are always metres on the ground rather than map
  units. This has been checked worldwide; the worst round-trip error is under a
  millimetre.
- **What has been checked.** The app's numbers are compared directly against
  depthmapX, the reference implementation the field uses. Since build 25 all
  three core numbers — how many streets are reachable, how far everything is in
  turning, and choice — match it on your own Alabang network (14,656 streets) at
  Rn, R1200 and R400: node count and choice exactly, total depth to the sixth
  decimal. Studies computed before build 25 say *re-run needed*.
- **Build 41 changes NAIN, not NACH.** NAIN now follows the paper (above).
  At short radii the map changes: on the owner's Alabang walkable study, 32%
  of streets change colour at R400, under 2% at R2000, none at Rn. Studies
  made earlier are updated the first time they are opened, from their own
  numbers, with no re-run, and give exactly what a fresh run would.
- **Builds 11–23 differ from builds 7–9** — the cleaning rules, the NAIN
  formula and the angular arithmetic all changed for the better. Re-run old
  studies rather than comparing across builds. Builds 11 to 23 are
  comparable with each other.

---

## 11. Where the methods come from

The **credits screen** (book icon on Studies) lists the research, software and
data this app stands on. The full methods contract is `docs/methods-spec.md`,
which states every rule and threshold and names its source — including the
places where the literature disagrees with itself and we had to choose.
