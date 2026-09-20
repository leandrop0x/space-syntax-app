# SpaceSyntaxApp — Punchlist (build 38, iOS/Mac; Android on 37)

**What has been done, in plain English.** Updated 2026-09-18.
Every build passes the ship gate: all nine engine entry points verified in the binary,
CFBundleVersion checked, iCloud entitlement checked.

Builds 12-25 were cut on 22-23 August from the Mac mini; builds 26-31 on 27-28 August
from the MacBook Air in Chicago. All reached TestFlight except 12 (locked machine)
and 13 (rejected for a stale version number).

| Build | What it added |
|---|---|
| 12 | The printed atlas (never installed) |
| 13 | Cross-device transfer, map regions, milestone saves, the route-rendering fix (rejected) |
| 14 | First run goes to the pin screen; library thumbnails and sorting; the foreground network filter |
| 15 | The straighten tool; the atlas before/after pages; all 1,027 map areas published |
| 16 | Atlas export stopped running out of memory; thumbnails made legible |
| 17 | Pins and corrections sync across your own devices |
| 18 | **Sharing finally works on iPad** — the reason no export had ever reached you |
| 19 | The classic 7-colour spectrum with real ranges; dark map ground; every cleaning action shown on the map |
| 20 | The printed page adopts the editor's own symbols; re-runs record cleaning positions |
| 21 | Atlas page furniture: floating legends, a constant map frame, white north arrow and scale bar |
| 22 | Satellite underlay lifted so the aerial is readable |
| 23 | **The satellite slider on screen now sets what prints** |
| 24 | Phone actions in a bottom bar; choice recalculated depthmapX's way |
| 25 | **The radius fix** — every finite-radius number now means what depthmapX's means, and choice matches exactly. Faster, too. |
| 26 | **Old studies say so** — anything computed before the radius fix shows "re-run needed" and offers a one-tap re-run. Plus GPS: a "use my location" button on the pin screen and the region downloader, typed coordinates now move the map, and a pin with no streets explains itself. First build cut away from the build machine (owner in Chicago). |
| 27 | **The foreground filter is a switch** — tap toggles it at a demanding default, long-press tunes it; the broken full-height empty sheet is a compact card. New radius chips: R4000 and R10km. |
| 28 | Accidental twin of 27 — the uploader renumbered a stale-stamped archive of the same code. Either installs; nothing differs. |
| 29 | **The foreground panel is back** — tap opens the slider and the every-radius/this-radius choice (drawn correctly now); long-press is the quick on/off switch. Apple's location-string warning closed. |
| 30 | **The engine sips RAM** — results stream to disk instead of existing in memory four times at the end of a run (what killed the Chicago R10k). The mid-run counts step no longer builds the whole payload to report two numbers. |
| 31 | **The buffer made visible** — CH/TD/NC layers for the whole fetched network, a broken white circle at the analysis edge, buffer streets tappable. Wide pipeline layout on Mac/iPad. Exports stream (byte-identical, minus a measured 12.7 GB spike). Time estimates recalibrated on the Chicago benchmark — big runs now honestly say hours. |
| 32 | **Runs fit the device** — radii traversed in passes sized to the device budget (numerically identical, proven twice), the extract read off disk instead of held as three strings, and every new study saves a results.bin that opens in about a second instead of tens. Long CLI runs report progress every 30 s. |
| 33 | **The app is SpaceSyntaxApp** on every home screen; the Mac gained pin/correction sync over iCloud, a real memory budget, and Developer ID signing (runs on any Mac now). |
| 34 | **The full atlas** — CH, TD and NC pages join NACH and NAIN; every map page shows the analysed buffer in a faded spectrum with the broken circle at the analysis edge; and a closing foreground-network section prints the streets clearing NACH ≥ 1.35, per radius and at every radius, with counts. |
| 35 | **Old studies, corrections and the desktop** — nothing new to see; the memory work of builds 30-32 continued underneath. |
| 36 | **The memory work, finished** — the extract is streamed into the graph (load peak 1400 -> 838 MB), every study's measures live in one columnar store instead of a map per segment (~200 MB per 80k segments), and long runs can estimate choice from a sample of origins: unbiased, about 2.8x faster, and labelled on the legend and every atlas page so it can never pass for exact. |
| 37 | **Reproducible exports, and an atlas that asks before it builds** — the export bundle now carries the corrections, the cleaning marks and a REPRODUCE.txt naming every file and the command to run the study again; gates live only where the network is edited; a study reopened from the library traces routes again; the cleaning says how many stranded fragments it dropped and how far they ran; and a sixth correction tool spares a roundabout the rule would collapse. On the desktop, exports open a save panel and write where you choose — the Mac had been hiding them inside its own container and pointing you at an iPad folder. And the atlas asks what to print, because a PDF costs its size squared: downtown LA at 10 km — 307,337 segments, five measures, eleven radii — made a 636 MB file that ate 48 GB of memory. The same study, chosen sensibly: 25 pages, 109 MB, 56 seconds. |
| 38 | **UPLOADED TO TESTFLIGHT 2026-09-18 — the pooled engine and SSC3 reach a phone for the first time.** Everything built the same day for the Mac (one-tap resume + the C1 fix, names, a way home from everywhere, re-run selectively/add radii/move the pin, frames, JPEG/PNG export, the partial-region-cover fix) plus the iOS 26 background-processing plumbing (compiled and shipped; not yet measured on a device — protocol in `docs/background-processing-protocol-2026-09-18.md`). A real bug found and fixed on the way: the small files a finished study writes in the background (its thumbnail, its atlas sidecar) could still be mid-write when the study folder was deleted or reused right after finishing — fixed so the app always waits for them first. Android stays on build 37 for now — its engine library needs the same rebuild, not yet done. The Mac also got a proper "install anywhere" download: `tools/notarize-macos.sh` notarizes and staples both the app and the DMG that carries it, and this build was installed and proven to actually launch clean (not just pass the signing checks that looked fine on an earlier build that still failed to open). |

*2026-09-18: build 38 uploaded to TestFlight and installed+verified on the Mac (notarized DMG). Android engine libraries still need a rebuild before an Android build carries any of this. The Android toolchain now also exists on the mini (JDK/SDK/NDK/cargo-ndk, matching the Air's versions), proved with a real cross-platform build — see HANDOFF §0a for two things it surfaced that need an owner decision: a Dropbox-synced signing-key file, and a build-android.sh glob bug now fixed.*

---

## Part 1 — New since build 11

### The printed atlas (issue #8 — was the biggest gap)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 24 | **PDF atlas export** | A proper printed report: cover, method note, then one A4 landscape map per measure and radius — the NACH sequence first, then NAIN. This is how findings actually reach clients, officials and reviewers. | Done |
| 25 | **Faded satellite underlay on every map** | The street network is drawn over a dimmed satellite photograph, so a reader who does not know the area can still see where they are. | Done |
| 26 | **North arrow and scale bar** | On every map page, so the sheets stand on their own once printed and separated. | Done |
| 27 | **Site pin with label** | The location you pinned is marked with a white pin and its name, so the reader can see what the study is centred on. | Done |
| 28 | **Imagery always fills the frame** | Earlier drafts left grey margins where the cached tiles ran out. The atlas now takes whatever zoom level the cache actually holds and crops to fill. | Done |
| 29 | **Coordinates kept as data when a study is named** | Naming a study no longer loses its position. The name is the title; the coordinates and the EPSG code appear in the data block. | Done |
| 30 | **Page numbers and consistent attribution footers** | Every page carries the same OpenStreetMap and imagery attribution, and its number. | Done |

### Doing real work on a phone without losing it

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 31 | **Milestone saves during analysis** | The long stage now writes a checkpoint as it goes. Work is no longer all-or-nothing. | Done |
| 32 | **Resume after a crash** | If iOS kills the app at 62%, the next run offers to resume from the last milestone instead of starting over. Verified by killing the app mid-run on purpose. | Done |
| 33 | **Analysis sub-steps** | The long stage now names what it is doing — building the segment map, running the angular traversal, finalising choice — instead of showing one opaque bar. | Done |
| 34 | **Size pre-flight with informed consent** | Before downloading anything, the app asks iOS how much memory it may actually use, estimates the study from its segment count and radii, and tells you the risk in plain words. It does not stop you. You decide, and the milestone saves make a big run survivable. | Done |
| 35 | **Study rename** | Studies are named, not labelled with GPS coordinates. | Done |

### Working anywhere, on more than one device

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 36 | **Map regions, worldwide** (issue #25) | Download an area once — anywhere on earth, 5 to 60 km across — and work offline from it afterwards. The app is no longer effectively Philippines-only. | Done |
| 37 | **Cross-device transfer** (issue #26) | Send a study, or just a pin, to another device. Fieldwork on the phone, writing up on the iPad. | Done |
| 38 | **Projection adapts to wherever you are** | The app picks the correct UTM zone from your pin's longitude and hemisphere. Verified worldwide against an independent geodesic calculation: worst-case round-trip error 0.78 mm. Measurement is always in metres on the ground, never in map units. | Done |

### Correctness

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 39 | **Route rendering fixed** | Traced routes were drawing "slashing" lines that were not in the network. The cause was real: each street's geometry was being joined in stored order, ignoring which end the route actually entered from. The engine now reports the entry end and the route is assembled in travel order. | Done |
| 40 | **Metric route shown beside the angular one** | The simplest route (least turning) and the shortest route (least distance) are drawn together. When they diverge sharply, that divergence is the finding — it is not a bug. | Done |

### The library, and the network the app is named after

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 41 | **First run goes straight to dropping a pin** | A new install explains itself and then opens the pin screen. Landing on an empty study list gave a new user nothing to do. | Done |
| 42 | **Study thumbnails** | The library shows each study as a little map of its own network, two per row, coloured the same way as the full results. A grid of coordinates tells you nothing; a grid of networks you recognise at a glance. Studies saved before this build have their thumbnails built quietly in the background. | Done |
| 43 | **List or thumbnail view** | A toggle between the picture grid and the compact list, remembered between sessions. | Done |
| 44 | **Sorting** | Newest first, oldest first, or name A–Z. Also remembered. | Done |
| 45 | **Foreground network filter** | Set a NACH value and keep only the streets that clear it. By default a street must clear it **at every radius**, not just the one on screen — so what survives is structure that does not depend on the scale you happened to choose. Everything below the threshold dims rather than disappearing, because you need the discarded network as context to read the shape of what is left. This is the idea the app is named after. | Done |

### Showing your work (issue #27)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 46 | **Straighten tool** | A fifth correction tool beside extend. Tap a street OpenStreetMap has drawn with a false kink and it becomes the straight line between its own endpoints. This is a correctness fix, not tidying: the analysis samples each street's bearing up to 15 m in from its ends, so a kink near a junction changes the turning cost of every route through it — which is exactly what sent your Madrigal route on that long detour. Endpoints never move, so nothing else in the network is disturbed. | Done |
| 47 | **Real curves are refused** | If the street genuinely bends, the tool declines and says so rather than flattening it. Straightening a real curve would be inventing geometry instead of repairing it. Covered by tests. | Done |
| 48 | **"Network as mapped" atlas page** | The atlas now opens with the street network exactly as OpenStreetMap holds it, over the satellite photo, before any rule has touched it. | Done |
| 49 | **"Network after cleaning" atlas page** | Facing it, the graph the analysis actually ran on, with every manual correction marked by shape — extended, straightened, linked, unlinked, gated — and a count. | Done |
| 50 | **Full pre-built map coverage published** | All 1,027 cells covering the 14 Philippine regions are live. A GitHub release caps at 1000 files, so cells are now sharded into 5-degree latitude bands and the app works out which release holds a cell from its own coordinate — no extra requests, and room to grow. | Done |


### Field fixes from the first real day of use (build 16)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 51 | **Atlas export no longer runs out of memory** | Exporting was killing the app. The cause was measured, not guessed: building the atlas re-read the whole study — 28 MB of JSON costing a transient 345 MB — in a second isolate, while the results screen still held its own copy of the same study. Two copies plus the PDF was more than iOS would allow. | Done |
| 52 | **Studies now carry a small atlas sidecar** | When a study is saved, a 3 MB companion file is written holding exactly what the atlas draws, in compact form. Exporting reads that instead of the payload, so it now costs almost no memory at all. Existing studies get one built quietly in the background. | Done |
| 53 | **Thumbnails: thinner lines** | Strokes were being drawn 3 to 12 pixels wide on a card only 160 pixels across, which is why they looked like blobs. They are hairlines now, from 0.4 to 1.7 pixels. | Done |
| 54 | **Thumbnails: satellite underlay** | Each card now shows the dimmed satellite photograph beneath its network, so you recognise the place and not just the pattern. | Done |
| 55 | **Thumbnails: an 800 m view** | Cards used to squeeze the entire study frame into a thumbnail, which at 5 km is an illegible smear. They now show an 800 m radius around the centre of the analysis. Colours are still classed against the whole study, so a card means the same thing the full map does. | Done |


### Pins across your own devices (build 17)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 56 | **Pins and corrections sync automatically** | Drop a pin on the phone and it appears on the iPad; rename a study anywhere and the name follows. Every manual correction — links, unlinks, gates, extensions, straightens — travels with it. No sending, no importing, no action from you. | Done |
| 57 | **Results deliberately stay put** | A study's results are 25–100 MB and belong to the device that computed them. What travels is the two kilobytes that describe the study, so a synced study arrives ready to run rather than eating your iCloud storage and your cellular data. Use "Send to another device" when you specifically want the results themselves moved. | Done |
| 58 | **Arrivals are marked and open where they should** | A study that came from another device but has not been computed here shows "tap to run", and tapping it opens the pin screen already set up rather than trying to open results that do not exist. | Done |
| 59 | **Nothing is ever deleted by syncing** | Sync only ever adds or updates. A study that exists in one place and not the other is copied, never removed — so a mistake on one device cannot wipe work on another. | Done |
| 60 | **Works fine without iCloud** | If iCloud is off or the device is signed out, the app simply stays local. No warnings, nothing blocked. | Done |


### The export bug, found properly (build 18)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 61 | **Sharing works on iPad** | Exports had never once reached you on the iPad. On iPhone the share sheet is a card; on iPad it is a popover, and iOS refuses to open one without being told which part of the screen it points from. Every share in the app was missing that, so the atlas and the export bundle were both built correctly and then discarded at the final step. The file was always fine — it just never got handed over. | Done |
| 62 | **A failed share now tells you where the file is** | The atlas is written before it is shared. If sharing ever fails again you are told it was built and where to find it (Files → On My iPad → SpaceSyntaxApp), instead of being shown a raw error after the wait. | Done |
| 63 | **A test that cannot be forgotten** | The build now fails if any share is added without an anchor. It reads the source rather than running the app, so it cannot quietly stop working. | Done |
| 64 | **Test fixtures rebuild in one command** | The atlas and thumbnail tests need a real study to run against, and that fixture lives in scratch space the system clears. It now rebuilds from real map data with `tools/make-atlas-fixture.sh`, and the tests skip honestly when it is absent rather than failing for the wrong reason. | Done |


### Showing the whole cleaning, not just the count (build 19)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 65 | **The classic spectrum, seven classes** | Red, orange, yellow, green, blue, indigo, violet — equal count per class, the convention the field reports in. Used everywhere: printed atlas, the map on screen, and the library thumbnails, so a colour means the same thing wherever you meet it. | Done |
| 66 | **A legend with real ranges** | Each colour now shows the values it actually covers and how many streets are in it, instead of just "low to high". The ranges are read back off the classification, so they cannot misdescribe it — and a class that nothing landed in is left out rather than printed as an empty band. | Done |
| 67 | **Maps on a dark ground** | The spectrum does not survive on white: yellow and pale green disappear and the rest lose their separation. Map pages are now dark, with the satellite photograph laid over that ground rather than faded towards white. | Done |
| 68 | **Every cleaning action is on the map** | T-junctions repaired, gaps healed, duplicates removed, stubs trimmed, slip roads and dual carriageways merged, roundabouts collapsed — each drawn where it happened, with counts. Previously only your own corrections appeared. | Done |
| 69 | **Positions in the audit log** | The engine recorded what every rule did but never where, so nothing automatic could be placed on a map. Every rule now records its point, and the command-line engine writes the same file — the checking rig will want to know where two implementations disagree, not only how often. | Done |
| 70 | **Unresolved dead ends are shown** | Every dead end left after cleaning is drawn, faintly, and counted. A genuine cul-de-sac and a street the data simply stopped drawing look identical to any rule; publishing the residue lets you judge it instead of trusting it. | Done |
| 71 | **Corrections drawn three times larger** | Manual corrections were 2.5 points on an A4 sheet holding thousands of streets — invisible at print size, which defeats a page whose whole job is showing what changed. They now carry a dark halo and stand apart from the automatic marks. | Done |


### The printed page speaks the app's own language (build 20)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 72 | **Re-running a study records its cleaning positions** | A real bug: the re-run path called the cleaning stage and threw its output away, and that output is the only place cleaning positions exist. So re-running produced a study whose atlas could show no cleaning at all while its cover page reported hundreds of repairs. | Done |
| 73 | **The atlas uses the cleanup editor's symbols** | White dots for junctions, peach diamonds for dead ends, green for repairs and joins, blue circle for unlink, peach square for gate — the same marks, in the same colours, as the editor on screen. Someone who has used the app does not have to learn a second vocabulary to read its output. | Done |
| 74 | **Junctions are drawn and counted** | Where streets genuinely meet after cleaning, shown on the printed page as they already were on screen. | Done |
| 75 | **A missing audit trail says so** | A study computed before positions were recorded now states plainly on the page that its automatic actions are real but have no positions, and that re-running will record them — instead of showing a nearly empty key beside a cover page reporting hundreds of repairs. Silence was the more misleading failure. | Done |


### Atlas page layout (build 21)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 76 | **The map frame is the same size on every page** | The legend used to sit above the map, and its height changed with the number of classes — so each page cropped its map slightly differently and the sequence could not be compared page to page. The legend now floats over the map instead, and the frame is identical throughout. The maps are larger too, since nothing above them takes a strip of the page. | Done |
| 77 | **Legends float over the imagery** | Bottom left, clear of the scale bar beneath. | Done |
| 78 | **North arrow moved to the upper left** | The first thing under the title, rather than a diagonal journey across the sheet. | Done |
| 79 | **North arrow and scale bar float white** | Drawn white with a soft dark halo instead of sitting on white plates, so they read over the photograph rather than punching holes in it. The halo matters where the imagery underneath happens to be a pale roof or bare ground. | Done |
| 80 | **The site pin is unlabelled and translucent** | It sits on the one spot a reader most wants to see, and the cover already names the location, so labelling it twice was redundant. | Done |


### The screen is the preview (build 23)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 81 | **The satellite slider sets the printed underlay** | Whatever strength you set on the results screen is what the atlas prints. The screen already drew its imagery the same way over the same dark ground, so the map on screen is the preview — not an approximation of one. | Done |
| 82 | **Because only the eye can judge it** | How much photograph the darkest classes can survive depends on the aerial under that particular study: dense red roofs behave differently from open ground or water. There is no number that is right everywhere, so the decision belongs where the evidence is — slide until violet and indigo still read, and print that. | Done |
| 83 | **The slider shows its value** | A setting that works for a city can now be repeated across studies instead of being eyeballed fresh each time. | Done |
| 84 | **Zero means no imagery** | A slider at zero prints a clean network map on a dark ground. That is a real choice and it is honoured rather than overridden. | Done |


### Checking our numbers against depthmapX (build 24)

| # | Item | What it means in plain English | Status |
|---|---|---|---|
| 85 | **The checking rig exists and works** | One command runs this app's engine and depthmapX — the software the whole field treats as the reference — over the same street network and reports where they disagree. This is the thing that decides whether our numbers can be cited. | Done |
| 86 | **All three core numbers now match exactly, at every radius tested** | On your real Alabang network, all 14,656 streets: how many streets are reachable, how far everything is in turning, and choice — all three match depthmapX at R400, at R1200 and with no radius limit. Choice matches to the last digit at both finite radii. Every synthetic test network passes too. This is the sign-off the engine needed before anyone can cite its numbers. | Done |
| 87 | **Phone actions moved into reach** | Six controls in the top row overflowed the screen and pushed Export off the right edge. Everything you press now sits in a bar along the bottom, with Export as a labelled button. | Done |
| 88 | **Choice now follows depthmapX's rule** | Where two routes are equally simple, depthmapX gives one the whole journey rather than splitting it. Ours now does the same. | Done |
| 89 | **The radius now limits the route, not just the destination** | This was the big one. When you set R800, the question is no longer "which streets lie within 800 m by the straightest route" but "which streets can I reach without ever going more than 800 m" — which is what depthmapX has always meant and what the literature means. A street reachable in 800 m by a turnier way round now counts. Every finite-radius number in the app changes as a result. | Done |
| 90 | **The engine got faster while getting more correct** | Same machine, same network: 14,656 streets with nine radii went from 7.9 s to 4.6 s. The new method does more route-finding but far less bookkeeping. | Done |


> **Important:** because of the cleanup and formula changes in build 11, numbers are **not comparable** with studies run on builds 7–9. Re-run rather than compare. Builds 11 → 23 are comparable to each other. **Build 24 changed how choice is calculated, so its numbers differ from 11–23. The next build changes every finite-radius number again — this time to match depthmapX — so nothing before it is comparable at R400 to R5000.**

---

## Part 1b — Android (2026-08-29)

The app now runs on Android as well as iPhone, iPad and Mac — same engine, same
numbers. Verified end to end on a virtual Pixel 9: it fetches its map, cleans
the network, runs the full angular analysis with milestone saves, and draws the
results with all five measures and the analysis-edge circle.

Four things had to be fixed that only Android would ever have shown:
its release builds are not allowed onto the network unless the app says so
explicitly (Flutter grants that only to test builds, so a released app would
have failed every download in silence); studies would have been written into a
folder Android is free to delete whenever it needs space; the engine is a
differently-named file on Android and was not being found; and the app had no
way to ask an Android phone how much memory it may use, so every size estimate
would have been a guess.

Not done yet: a proper signing key (the app installs by hand today, which is
fine for testing and not enough for the Play Store), and pin sync — that runs
on iCloud, which Android has no part in, so an Android device keeps its own
work.

*2026-09-18: the upload key exists (`~/keys/spacesyntaxapp-upload.jks`, made
2026-08-29) but its password sat in a Dropbox-synced file for an unknown
stretch before being moved to `~/keys/spacesyntaxapp/key.properties`, outside
the repo, on the mini. **Owner decision: rotate before the first Play
upload** — a fresh key made with `tools/make-android-key.sh`, cheap and
clean, rather than shipping on one whose exposure window is uncertain.*

---

## Part 1c — Audit findings, 29 August 2026 (full report: audit-2026-08-29.md)

The whole codebase was read with one question: how do we run the largest networks
without eating ourselves into a memory hole? The numbers are right and nothing
secret is in the repository. Memory at scale is six separate spikes, each with a
bounded fix. Ranked by what unlocks the most:

| # | Finding | Severity | Effort |
|---|---|---|---|
| C1 | **DONE 2026-09-18** — Resuming a batched analysis after the device's memory changed could double-count radii. Fixed at the root rather than by refusing: the checkpoint (now "SSC3") records how far EACH RADIUS has got instead of a group number, so any grouping resumes it exactly; it also records the radius values, a fingerprint of the analysed network and of the origin set, and refuses — with a reason, touching nothing — a checkpoint for other radii, another network or other sampling. SSC2 checked only the counts, so swapping one radius for another of the same count, or changing a gate, would have resumed silently with wrong numbers too. Proof: 160 interrupted-and-resumed runs (every save cadence, four groupings saved × four resumed, five stopping points) byte-identical to one uninterrupted run; mutation-tested — reintroducing the accounting error fails it at once. | **Critical** | Small |
| H1 | Loading a map keeps every OSM tag on every street; the engine uses about a dozen. Ten times the file, in memory, before analysis starts | High | Small–medium |
| H2 | The as-mapped preview is built as one giant document, twice, on top of H1 | High | Medium |
| H3 | Thumbnails re-read the whole study as text at library open (~1.5 GB for Chicago), and every big study will do it on next open | High | Small |
| H4 | The results screen keeps an object and a 55-entry dictionary per street (~1 GB at 266k) and draws each street separately every frame | High | Large |
| H5 | Worker memory is rebuilt and zeroed every chunk (~120 GB of churn per run); worker count never adapts to the device | High | Medium |
| H6 | The pre-flight checks memory but never free disk — on a Mac, disk is the real ceiling, and it is what killed the LA run | High | Small |
| M1–M8 | Estimator overshoots 3–4×; per-frame recomputation; unbounded zip import and tile cache; stale Android engine binaries; no read timeouts; string duplication in the graph; slow checkpoint reads. **M6 done** (Overpass read timeouts, 2026-09-18); **M8 done** (checkpoints read in 512 KB blocks, 2026-09-18) | Medium | Small each |
| L1–L9 | Null guard at the bridge, cached library handle, release profile, 19 lints, a production test hook, stale doc copies. **Done 2026-09-18:** L1 (null guard), L4 (19 analyser issues down to 1 — the dead `_rerun`, which §2 removes), L5 (the `ss_autorun` hook documented as the test hook it is) | Low | Minutes each |

| P6 | **DONE 2026-09-03 — the desktop saves files where you ask** (owner: the desktop app is not exporting PDFs, especially for large studies) | Two separate defects, found by building the atlas headlessly on the two largest studies rather than guessing. **The build was never broken**: LA (80k segments) produced 187 MB in 48 s, Chicago (202k) 383 MB in 104 s. What was broken was the DELIVERY - the Mac opened a share sheet, and on failure told the analyst to look in "Files > On My iPad", which does not exist on a Mac; the file itself sat in the sandbox container where nobody would find it. macOS, Windows and Linux now open a save panel and write the file where you choose, for the atlas AND the study bundle; phones keep the share sheet. **And the files were too big to be useful**: the atlas frames the study area but the analysed network reaches twice as far, so most segments were written into the PDF only to be clipped by the reader. Culling what cannot land on the page, plus dropping vertices closer together than a third of a point (finer than any printer resolves, and the last vertex is always kept), took LA from 187 to 82 MB and Chicago from 383 to 178 MB, with build times halved to 20 s and 38 s. |

| P7 | **DONE 2026-09-05 — the atlas asks what to print** (owner: it crashed during export; it took up 48 GB of RAM/drive space, I had to force quit it — I ran it for LA) | The cause was found by reading package:pdf rather than guessing. It assembles the whole document in one buffer, and that buffer grows by a flat 64 KB at a time — every growth copies everything written so far. The cost of a PDF is therefore QUADRATIC in its finished size: a 120 MB atlas copies about 120 GB of memory and takes seconds; the 636 MB one downtown LA produced copies about 3 TB, and leaves a fresh 636 MB of garbage behind every 64 KB written, faster than the collector can clear it. That is the 48 GB, and no amount of culling geometry would have fixed it — the study is 307,337 segments and five measures across eleven radii is seventy pages of them. So the atlas now asks. Before it builds, you pick the measures and the radii and say whether you want the foreground section, and it shows the page count and the size as you tick — the estimate is calibrated on real builds and lands within ten per cent. Large studies open pre-trimmed to the two measures an atlas is usually read for; small ones still offer everything, as before. Past 250 MB the Build button refuses, because a phone has no chance at that size and a laptop grinds: take the atlas in two passes instead, different measures, same study. Measured on the study that crashed: 25 pages, 109 MB, 56 s, 2.2 GB peak. Also fixed: the buffer caption printed an em dash the PDF font cannot draw, so twenty-two pages were silently losing a character. |
| P8 | **DONE 2026-09-18 — the memory study: it was one fold** (owner: "this is a 48gb mac mini m4pro - i cant fathom how this thing can singularly zap all that ram and headroom"; "is there a way to limit the memory it has to consume") | A 246k-street, 11-radius Manila study reached 10–19 GB and thrashed the mini twice in a day. Measured with the engine driven exactly as the app drives it (2,000-origin chunks, 14 threads): **as shipped 10.29 GB peak** (one working set per rayon *split* — 40–60 per chunk, not one per worker as H5 assumed); one set per thread 1.99 GB but 55% slower (cores idle at the tail of every chunk); **pooled working sets 2.54 GB, 6% faster** — pieces borrow a set and return it, so live sets ≤ threads while stealing continues. Unsampled sums are whole bin counts, so results are bit-identical; 35 engine tests pass. Second cause: the macOS budget was a constant 60% of RAM, so the planner never saw Synology Drive holding ~40 GB and planned every run as if it had 31; it now reports live free memory like iOS. Proof in the app: the same study finished at a **3.9 GB peak** for the whole app across all four stages, the last two-thirds of stage 3 in 36 minutes at a flat 3.0–3.1 GB. H5 is closed; **C1 is still open** and is now the next item (P9). **Update:** committed, and reached the phone in build 38 (row 38 above) — the Android library is the only one still on the old fold. Full record: HANDOFF §0a (2026-09-18), `docs/ux-round-2026-09-18.md` §0. |

## Part 1a — Logged for later (owner requests, not yet started)

| # | Item | Plain English |
|---|---|---|
| P1 | **DONE (build 31)** — side-panel pipeline layout on big screens | On the Mac and iPad the pipeline screen still stacks everything vertically — warning, map, then the four stage cards — so the map is squeezed and the stages scroll. On wide screens the stage cards should live in a side rail and the map should own the canvas, the way the pin screen already does it. Phone keeps the vertical layout. While in there: the memory warning says "iOS will stop the run" even when it is shown on a Mac — the wording should know where it is. |
| P2 | **DONE (build 31)** — buffer layers + the edge drawn honestly | The analysis already computes the whole fetched network (every segment is an origin — 211k in the Chicago run), but the results screen only shows NACH/NAIN inside the study circle and crops the rest. Instead: (a) add the raw measures — node count, total depth, choice — as selectable layers per radius, shown for the FULL fetched network, so the computation already paid for is not thrown away; (b) stop cropping the display — draw the whole network, and mark the effective-analysis boundary (Rmax inside the 2xRmax fetch, e.g. the 10k circle within the 20k map) as a broken white line, so how edge effects build up toward the fetch boundary at high radii becomes something you can SEE and teach, rather than something the crop hides. Feasibility RESOLVED (2026-08-28, from reading seg_features in ss-ffi): the payload ALREADY carries NC, TD and CH per radius for every segment, buffer included — no engine change needed; this is purely display work in the results screen. |

| P3 | **DONE (builds 30-32)** — memory-bounded runs | COMPLETE 2026-08-28 — the biggest spike is gone: (1) ✅ the engine now STREAMS engine_out.json to disk itself (stage_normalize takes payload_path; one segment in memory at a time), so the payload no longer exists four times over at the end of a run — that fourfold peak is what killed the R10k after 88 minutes; (1b) ✅ the sealed analyze stage returns counts only, instead of building the entire payload so the app could read two integers. Still open: (2) radius batching in the engine — the "memory budget knob" where the app estimates and SPLITS the radius set to fit the device (engine working memory scales with segments x radii x 2; measured 1.1-2.3 GB engine-side at 211k x 11); (3) display-open still costs one full JSON decode (~2 GB transient at 211k) — the deeper fix is a binary results format read lazily per layer, the atlas.bin pattern applied to the main payload; (4) the 123 MB extract JSON parsed in one piece — stream it. iOS has no swap ever (1-3 GB, then killed), so peak reduction is the only lever there; macOS swap is capped and self-reclaiming. Also: (5) the run-time estimator badly underestimates at metropolitan scale — it told the owner 88 minutes per attempt for a study that consumed 17+ CPU-hours (2+ hours wall on a 10-core M4); its cost model needs the real Chicago timing as calibration once the run completes. |

---

| P5 | **Analysis that sips memory instead of climbing into a hole** (owner, 2026-08-29: "still crashing at 10km" — on the MacBook Air, out of SWAP space on the disk) | STUDIED 2026-08-29 on the crashed run itself. The LA R10k attempt left a checkpoint recording the problem exactly — **266,120 segments, 11 radii**, dead at the start of the second radius group — and its 142 MB extract was still cached, so the same network was re-run under measurement.
**WHAT THE ENGINE ACTUALLY COSTS.** Measured, not modelled: it plateaus at **about 2.0 GB** for this network (10 workers, 11 radii). The parallel traversal allocates one accumulator set per worker and no more — instrumented count was 17, so rayon is not over-splitting — at 3*radii*n*8 for the accumulators plus (8n + 18*n*radii) for the traversal state, i.e. ~125 MB per worker at 11 radii. Radius batching cuts BOTH of those terms (125 MB/worker at 11 radii, 58 at 5, 13 at 1) and is doing its job. Two things it does not touch: the **load spike of ~1.4 GB** while a 142 MB extract parses into roughly ten times its file size (measured at t=20-60s, falling to 835 MB once the graph is built), and the **~250 MB graph** itself, mostly per-segment strings.
Memory does climb through a run — 1.13 GB to 1.89 GB over seven minutes — but not from a leak: worker accumulators are allocated zeroed, and the OS commits a page only when something writes to it, so residency spreads as choice accumulation reaches more of the network. It converges rather than running away.
**SO WHY DID A 17 GB MACHINE DIE?** Because on macOS the memory ceiling is not RAM, it is **free disk**: swap is a file, and when the disk cannot grow it, the system reports running out of application memory and starts killing. The engine's 2 GB is survivable alone; it was 2 GB *plus everything else resident* against a disk squeezed by roughly 20 GB of toolchains installed the same week (Android SDK 9 GB, Flutter 3.9, Gradle caches 3.7, Xcode 3.7) — and studies of this size are themselves heavy on disk (LA: 108 MB payload + 40 MB results.bin + 19 MB atlas; Chicago: 283 MB + 50 MB; plus a 142 MB extract cache and a 70 MB checkpoint rewritten as it goes).
**THE MISSING GUARD, and the cheapest fix: the size pre-flight checks memory and never checks free disk.** On macOS that is the wrong ceiling to check. It should refuse — or at least warn as loudly as it does about memory — when free disk is not comfortably larger than the study's own footprint plus room for swap.
**ITEMS 1-4 DONE 2026-09-03; 5-8 stay on the roadmap below.** What the work
actually bought, measured on the LA network that crashed (266,120 segments):
the load peak fell from ~1400 MB to ~1170 MB by naming the thirteen OSM tags
the engine reads and letting serde skip the rest of the tag cloud (a 20 km
extract carries ~1.45M ways, so this is ~450 MB there); the free-disk guard
now refuses a study whose files plus swap headroom will not fit, which is the
failure that actually happened; the worker cap exists but is deliberately a
last resort — measured, 10 workers to 4 cost 36% of throughput for 27% less
memory, so it engages only when per-worker state will not otherwise fit; and
results are published after every radius group, proven by a test that opens
the interim payload and checks it lists exactly the radii finished.
**Item 6 DONE 2026-09-03.** Each segment carried its own `Map<String, double>`
of 50-55 measures whose keys are identical for every segment — roughly 2.6 KB
of hash table and boxed doubles each. The numbers now live in one flat
Float64List for the whole study and each segment reads a row of it through a
`SegValues` view, so `values[key]` still works at all thirteen call sites.
**Measured on the completed LA study (80,388 segments), in-process peak RSS:
877 MB columnar against 1078 MB with the old maps — 201 MB for 80k segments,
so roughly 2.6 GB at a 20 km study.** The JSON and binary parsers are proven
to produce identical values by the existing field-for-field test.

**Item 2 FINISHED 2026-09-03.** The ways are now streamed into the graph
builder instead of being parsed into a Vec first, so the extract and the graph
never occupy memory together. The builder needs two passes over the ways —
count how often each node is shared, then cut ways into edges at the shared
ones — so it reads the file twice; the second read comes off the page cache
and costs far less than holding the ways would. **Measured on the LA network:
load peak 1400 MB originally, 1167 after the tag change, 838 MB now — a 40%
cut.** Proven identical by a test that runs the whole pipeline both ways, in
memory and streamed, and compares the payloads byte for byte.

**THE PLAN, in order. Effort is rough; "buys" is what becomes possible.**
1. **Free-disk pre-flight** (hours) — the guard that is simply missing. Refuse or warn when free disk is not comfortably larger than the study's own footprint (payload + extract cache + checkpoint) plus room for swap to grow. Buys: this crash class stops happening.
2. **Stream the extract** (a day) — parse OSM incrementally instead of building a whole document in memory. Buys: removes the largest single spike (1.4 GB at 10 km, 3.2 at 15, 5.7 at 20), which at 20 km is the difference between starting and not. Last open P3 item.
3. **One radius per pass, and cap workers, on big runs** (hours) — memory scales linearly with workers, wall-clock does not; 4 workers instead of 10 costs perhaps 20% time for 60% less memory. Buys: per-worker state at a million segments drops to ~0.5 GB.
4. **Publish results after EACH radius group** (a day) — the engine already runs Rn last and checkpoints every group, but writes nothing until all groups finish. Buys: at 15 km every finite-radius map is open and printable in ~5 hours instead of waiting ~32 for Rn; at 20 km, ~11 hours instead of ~5 days. Highest value per hour of work on this list.
5. ~~**Slim the traversal state**~~ **DROPPED as not worth it** — measured
   rather than assumed: at 20 km with one radius per pass the per-worker
   traversal state is 27.7 MB, of which the flags array (all that packing
   could remove) is 2.1 MB. That is 8%, about 20 MB across all workers, for a
   change to the middle of oracle-validated code. Depth and prev are both
   4 bytes and neither is removable while choice is computed. Not worth the
   risk.
   ~~original text~~ (a day) — the route-back-pointer array exists only for the choice walk, and flags can be bits. Buys: about a third off per-worker state.
6. **DONE 2026-09-03 — columnar results** (was 2-3 days) — today every segment becomes a Dart object carrying a 55-entry map; at a million segments that is ~3.5 GB just to look at a study. Typed arrays per measure instead. Buys: 15 km+ becomes VIEWABLE, not merely computable, and drawing gets faster.
7. **Origin tiling with a file-backed accumulator** (2-3 days) — process origins in tiles, accumulate into a memory-mapped file, checkpoint per tile. Buys: peak memory becomes independent of network size, and a run survives quit, sleep and restart.
8. **DONE 2026-09-03 — sampled choice, labelled.** Choice is a sum over
   origins, so running a random sample and weighting by the reciprocal of the
   rate estimates it without bias; node count and total depth are NOT sums —
   each belongs to its own origin — so every in-study segment still runs, and
   any segment that did not run reports its node count and total depth as
   UNKNOWN rather than zero. **CORRECTION to the estimate this item was
   planned on: the speedup ceiling is about 4x, not 10x.** The app's own
   2xRmax rule makes the study circle a quarter of the fetched area, and all
   of those origins are mandatory, so 15% buffer sampling gives ~2.8x: 20 km
   goes from ~5 days to ~1.8, and 15 km from 32 h to ~12. Worth having, but
   it does not turn days into hours on its own. Proven by three tests: a full
   sample is bitwise identical to the exact computation, the mean of 300
   random half-samples lands within 5% of exact (unbiasedness is a claim
   about the average, not about one draw — a single draw on a small grid can
   be 70% out), and an end-to-end run through the FFI keeps every in-study
   node count and total depth exact while labelling itself. The label travels
   in the payload, the binary sidecar and the atlas sidecar, and shows on the
   map legend and every atlas page footer with the fraction and seed, so a
   sampled study can never be mistaken for an exact one.
Two small ones that belong with these: **recalibrate the size estimator** against the measured anchors (it guessed 961,900 segments where there were 266,120, and models none of the load spike), and **show the honest split in the pre-flight** — "finite radii ~5 h, plus Rn ~27 h" rather than one number.
**WHY THE CLOCK LOOKS LIKE THAT.** Measured on this machine: Chicago (202k segments, 11 radii) took 2 h 39 min on the clock = 24 CPU-hours across ~9 effective cores. Extrapolated: 10 km ~5 h, 15 km ~32 h, 20 km ~5 days for all radii — but WITHOUT Rn those become 1.5 h, 5 h and 11 h, because Rn is 71%, 85% and 91% of the bill respectively. Rn is genuinely all-pairs; a million streets means a trillion relationships. That is the method's arithmetic, not a defect, and it is why item 4 matters so much.
**Housekeeping that would have prevented this run from dying**: keep a big study off a machine that is also running an emulator, Gradle daemons and Xcode, and keep several tens of GB free before starting one. The Mac left no crash report, which fits a system-level memory kill rather than an app fault. |
| P4 | **Someday: R20k, the whole-metropolis run** (owner, 2026-08-28, "not yet hahaha") | Feasible since the P3 engineering: an 80 km window, ~500-700k segments, roughly 300 CPU-hours (~a day and a half on the M4, CLI under caffeinate, progress heartbeat on). Batching bounds the memory; results.bin keeps the open fast. Worth pairing with Rn when it happens: where R20k and Rn diverge IS the metropolitan edge structure. Mac only — never the iPad. |
| P9 | **DONE IN THE TREE 2026-09-18 — one-tap resume, never re-enter the study** (owner, 2026-09-18: "Should also be able to resume properly. Not have to bloody load the coordinates again") | Both interruptions that day left the Library BLANK: the manifest was written only when a run finished. Now `meta.json` is written when a run STARTS (pin, name, radii, settings, gate list, plan, `status: running`); Studies lists unfinished studies with an INTERRUPTED badge and "Interrupted - 32% done, saved 10:53" read from the checkpoint header, a banner at the top offers **Continue**, and one tap runs the pipeline straight through with the study's own settings — stage 3 resumes, nothing is re-typed. The study keeps its own copy of the map until it finishes, so a later study's fetch cannot change the network under the checkpoint. The run now outlives its screen (P12): leave mid-analysis and Studies shows *Running now - 45%*; tap it to come back; **Stop** saves first. The pin screen warns before different radii would discard a saved analysis; the engine refuses, with a reason, a checkpoint made for anything else (C1). Analysis now flows straight into normalisation: the finished analysis used to live only in memory until stage 4 was pressed, and the checkpoint was already gone. A last checkpoint is written at the finish line and cleared once results are on disk. Folders from before manifests (a checkpoint and nothing else) are listed too. Tests: engine 5 new (resume equivalence ×160, refusals, save-now, the finish line, the header layout pinned to a fixture both sides read); app `study_store_test` 8, `study_run_test` 2 (stop, list, continue regrouped, byte-identical; a refused checkpoint stays untouched), `navigation_test` 5. |
| P10 | **Regions landing page** (owner, 2026-09-18: "a separate landing page containing all the downloaded regions") | DONE IN THE TREE 2026-09-18, not yet built into the app: the old combined screen is split into a **Regions page** (every downloaded area as a card — map, size, cells, OSM vintage, the studies inside it, Resume / Download again / Delete-with-confirm) and a separate **Download an area** step. Region manifests are now written FIRST and mark themselves incomplete, so a download the app did not survive still shows and can resume; folders from before that (the London stub) are listed from their cells. Overpass reads now time out at 120 s (audit M6) — a stalled mirror had hung London at cell 3. `test/regions_test.dart` 3/3. **Same day, owner: "place a pin on a region without having to enter coordinates"** — the pin map had no mouse-wheel zoom and no zoom buttons (on the mini with a mouse it could not zoom at all, which is why coordinates were being typed), opened at a fixed street-level zoom, and never showed regions. Now: scroll-wheel zoom about the cursor and + / − buttons; downloaded regions outlined and named on the pin map; tapping a region's map (or *New study here*) opens the pin screen framed on it with the pin at its centre; region chips on the pin screen frame the map on any region; a live line under the coordinates says whether the pin's 2 × Rmax map loads offline from the region, runs past its edge, or comes from the network. |
| P11 | **DONE IN THE TREE 2026-09-18 — names for studies and regions** (owner: "so that we arent guessing what these bearings are for") | A study is named before anything is computed: the pin screen has a name field filled with a suggestion from the map itself — the two most important named roads within 600 m of the pin (by class, then presence), prefixed by the downloaded region it is in: "London — Oxford Street · Regent Street". Read from the region's own cells, never a geocoder. Outside a region the suggestion arrives when Load has read the map, in the pipeline header (tap to rename). The name is carried into the pipeline and results headers, the Mac window title, the atlas, exported file names (`study_<name>_<lat_lon>.zip`, `atlas_<name>_<lat_lon>.pdf`) and the Library; coordinates stay beside it as the reproducibility key; folder ids never change. Regions: a blank name is replaced by the most frequent trunk/primary road name in the first cells ("Oxford Street area"), a folder id is fixed at creation, and the pencil on each card renames the manifest only — resuming a renamed region no longer creates a new folder. `study_names_test` 8. |
| P12 | **DONE IN THE TREE 2026-09-18 — a way back to Studies from everywhere** (owner: "right now we dont have any at all - have to close the app") | Found on the way: the pin screen had no back control at all on a Mac — no button, no swipe — which is the literal "have to close the app". Every screen now has Back and a house for Studies side by side; `Esc` / `⌘[` go back (Esc in a text box leaves the box first), `⌘⇧H` goes to Studies, `⌘R` to Regions; the Mac has a native Go menu with the same; the window title names the screen ("Makati CBD — Results"). Leaving the pipeline mid-run is safe: the run carries on and Studies re-attaches (P9). The phone's results toolbar shrinks its measure toggle to fit rather than overflow. |
| P13 | **DONE IN THE TREE 2026-09-18 — frames: a presentation extent inside the study** (owner: "tighten the presentation (the broken line circle) so that we can zoom into a specific area") | A frame is a named view: a centre and a GROUND extent (not a zoom level — a frame saved on a phone fills a Mac window with the same area, and an export knows what to draw), plus the measure, radius, foreground filter and labels on screen. Chips fly the map there (again after wandering off), × leaves, hold or right-click to rename, replace with the current view, change dimming, delete; saving suggests a name from the roads near the view's centre. Optional dimming outside the frame's rectangle or its inscribed circle — dimmed, never removed — with the dashed study circle drawn after, undimmed, and the legend saying where values are valid. The circle never moves. In `meta.json` via `updateStudyMeta`, so frames survive restarts and travel with transfers. `frames_test` 2 (round trip; save, wander, return exact to 1e-6, survive restart). |
| P14 | **DONE IN THE TREE 2026-09-18 — JPEG / PNG of a frame, styled like the atlas** (owner: "export individual jpegs - similar formatting and legend to the pdfs but showing specifically a certain area we zoom into") | `lib/sheet.dart` lays a frame out with the atlas map page's own geometry (A4 landscape in points: margins, title row, legend 14 pt in and 34 pt up, north arrow, scale bar, footer) scaled to 2048/3000/4096 px; JPEG q92 in a background isolate (`package:image`, already in the lock file) or PNG; imagery topped up at the zoom the pixel width deserves; this view, any frame, or all frames (a folder on the Mac, the share sheet on iOS); named `<study>_<frame>_<measure>_R<r>_<w>px`. The PDF painter is untouched, but its words and numbers now come from shared functions and the sheet reads the same AtlasData, so the class breaks are the atlas's. `sheet_test` builds the real atlas uncompressed and finds every legend value the picture prints among the PDF's words, for every measure and radius; and checks a rendered sheet's size, page, spectrum and signatures. The 246k Manila study renders a 3000 px sheet in ~3 s. Issue #8. |
| P20 | **DONE IN THE TREE 2026-09-18 — the atlas scale bar was in projection metres** (found matching the picture's furniture to the atlas) | The page is drawn in Web Mercator display metres, stretched by 1/cos(latitude); the bar took them for ground metres, so "500 m" spanned 500 x cos(lat) m of ground — 3% short in Manila, 26% in Chicago, 38% in London. The broken circle beside it always converted. Both the atlas and the pictures now size the bar in ground metres. No analysis number moves; atlases printed before this carry the short bar (the user guide says to trust the circle). |
| P21 | **DONE 2026-09-18/19 — build 39 preparation: the ship gate now tests both Mac architectures, and two build-tooling safety gaps are closed** (owner-directed, after the universal-Mac-build episode) | `tools/build-macos.sh` now runs the full engine test suite twice — natively and again `--target x86_64-apple-darwin` under Rosetta — before building anything, and keeps a plain untargeted `cargo build` alongside the two architecture-specific ones (`flutter test`'s own FFI bridge test loads the engine from the untargeted path; removing it would have broken that test silently). Real measurement, not assumption: the same Paris extract (111,175 segments) run through `ss-cli` on both architectures at R1200 — NC, TD and NAIN identical on every segment; CH (and NACH, which derives from it) differ on 0.33% of segments, Spearman ρ 0.9999999999994351 — practically the same map, but not bit-identical, consistent with a near-tie in choice's tie-break landing differently when the two chip families' floating point disagrees in the last digit (see HANDOFF §0a for the full numbers). **Two tooling gaps closed, prompted by two real near-misses the same night**: `tools/notarize-macos.sh` now REFUSES to build a DMG at a path that already exists, rather than silently deleting it (this is what let a validated, still-needed file be overwritten before an independent reviewer had finished checking it); `tools/build-android.sh play` now checks that `key.properties`' named keystore file actually exists, not just that `key.properties` itself does (a stale synced copy would otherwise have quietly become a debug-signed Play build). `tools/make-android-key.sh --rotate` is written — moves an existing key + password to `~/keys/retired-<date>/` without ever opening either — but deliberately NOT run: the session that writes a secrets-handling tool having just mishandled a secret is not the session that should run it. See `feedback-never-cat-secrets-files` and the two 2026-09-18 corrections in HANDOFF §0a for why. |
| P15 | **DONE 2026-09-18 — Re-run selectively; add radii exactly; move the pin** (owner: "rerun certain analysis - selectable per existing study - maybe even relocate the pin") | Radii are provably independent (analyze.rs's `merge_group`), so **adding radii to a finished study is exact** and costs only the new radii, never Rn again. The engine now hands back `graph_fp`/`origins_fp` — a fingerprint of the exact graph and origin set it analysed — from `stage_analyze_chunk` and `stage_normalize`, and stores it in results.bin's trailer and every study's `meta.json`; no traversal code changed, no new FFI symbol. Add radii runs a fresh session for ONLY the requested radii, checks its fingerprint against the study's, and — only if they match — unions the two already-finalised results verbatim (`lib/radii_merge.dart`, `lib/results_bin_io.dart`): every OLD value is copied byte for byte, never recomputed, so there is no rounding-composition risk. A radius bigger than the study's own largest is refused before it computes anything (it would need a bigger map, which is what Move pin is for) — `lib/rerun.dart`'s `radiusFitsExistingMap`. Remove radii drops columns with no engine call at all. **Move pin is a full re-run** over the new map (`lib/move_pin.dart`) — choice sums every street's routes, so a stitched result would no longer match depthmapX — but the name, radii, private-roads setting and every gate/edit that still falls inside the new map carry over into a new study linked to the old via `derived_from`; what falls outside is counted and dropped, never silently. The results screen's dead `_rerun` is gone, replaced by a real "Re-run…" sheet (Add radii / Remove radii / Recompute all / Move pin) on both the results screen and the Library's long-press menu. Tests: `add_radii_from_independent_sessions_matches_one_shot` in ss-ffi proves the numerical guarantee bitwise (unsampled, against a one-shot run — mutation-tested: a wrong radius in the "added" session fails it); `radii_merge_test.dart` and `results_bin_io_test.dart` prove the merge/write logic structurally (17 cases, mutation-tested); `add_radii_test.dart` proves the whole app path end to end against the real engine, byte for byte against a one-shot run; `move_pin_test.dart` proves the carry/drop geometry and that a moved study renders "tap to run". |
| P17 | **DONE IN THE TREE 2026-09-18 — the fast results file was never used** (found while reading the resume path) | The app opens `results.bin` only if it is at least as new as `engine_out.json`, and the engine wrote it two seconds FIRST — so every finished study's sidecar was rejected and the app decoded the whole JSON on every open: 373 MB for the 246k Manila study, a multi-gigabyte transient where the sidecar reads in a second. The engine now writes the payload first, both files atomically (a half-written publish no longer leaves a truncated study), and the app allows the gap studies saved before the fix carry. Numbers untouched. |
| P18 | **GUARDED 2026-09-18 — a study bundle could carry another study's tables** (found while naming exports) | "Study bundle (zip)" packs `export_latest`, which the MOST RECENT run writes — so exporting an older study's bundle packaged the newest run's CSV and GeoJSON under the older study's name. It now refuses and says so; the atlas and "Send to another device" are unaffected. A proper fix — writing any study's tables from its own `results.bin` on demand — is 460 MB of tables for Manila, so it is left for a decision rather than done silently. |
| P19 | **DONE 2026-09-18 — use the part of a region a map overlaps** (found checking the London run) | The pin-screen line said a map that runs past a region's edge takes "the rest" from the network; in fact a region was used only when it held the WHOLE map, so everything was fetched again from Overpass (London at R10k: 64 tiles, and the region's own cells unused). `acquireExtract` now reads every 0.05-degree cell the fetch box needs from ANY downloaded region that already has it — not just one region that fully covers the box — and fetches only the cells still missing, one at a time, the same way a region download does. A cell absent from disk counts as a confirmed-empty water cell (not a fetch target) only when a COMPLETE region's extent contains it; an interrupted region proves nothing about cells it never reached. A fetched cell is saved into whichever downloaded region's extent contains it, so the gap closes for next time. The pin-screen line now reports real cell counts ("uses N downloaded cells and fetches M more") instead of the untrue "the whole map comes from the network". Tests: `region_cells_test.dart` proves reading-from-disk-plus-fetching-the-gap assembles byte-identical nodes and ways to fetching all the same cells fresh, plus the confirmed-empty and incomplete-region and save-back cases (6 tests). |
| P16 | **PLUMBING DONE 2026-09-18, NOT YET MEASURED on a real device — see docs/HANDOFF.md §0a — Background legs on iPhone and iPad** (owner: "Cant it run on the background"; "Continued processing sounds like it should work because the task ultimately has a beginning and an end") | iOS suspends a backgrounded app; no compute mode exists, and the audio/location tricks are App Store rejections. **iOS 26 continued processing tasks** are the sanctioned path for exactly this — a user-started, finite, progress-reporting job. `ios/Runner/AppDelegate.swift` registers the task type at launch and submits a request when analysis (stage 3) starts; its `expirationHandler` — treated as normal, not an error — is wired straight to the same `requestStop()` the analyst's own Stop button already uses, which checkpoints at the next chunk boundary (already every chunk while backgrounded, P9/C1). `lib/continued_processing.dart` is the Dart side: a no-op off iOS or below iOS 26, so the floor stays iOS 15 and nothing about existing behaviour changes. **What "done" still needs, and cannot be done from a desk**: measured on the owner's own iPhone and iPad with a ~30k-segment and a ~200k-segment study — legs allowed, minutes per leg, memory ceiling, battery per hour — and the 3-second grace window in the expiration handler is a guess (Apple does not publish one) that measurement may need to change. Two real iOS 26 bugs found while researching this, both still open on Apple's own bug tracker as of iOS 26.2 beta 3: the task can silently pause when the device is genuinely LOCKED, not just backgrounded (FB19916760 — an assertion Apple's own engineer called "an oversight"), and registration has been reported flaky between OS point releases (resolved itself without a code change in the one case found, cause undetermined). Neither is this app's bug to fix, but both belong in the device-measurement notes. Metropolitan studies still belong on the Mac, sent to the phone afterwards. |
| P21 | **DESIGNED 2026-09-20, not started — the walkable network** (owner, after Barcelona's core, Venice and Tokyo: "a lot of the finer grain streets and pedestrian lanes/paths have disappeared … a large part of the spatial narrative is lost without these") | The lanes ARE downloaded — the app asks OpenStreetMap for every street, path and stair, and the pre-built cells keep them too, so nothing needs downloading again. The engine discards them at its first step because every study runs on the network for vehicles; a pedestrianised street marked "no motor vehicles" is dropped as well, filed as private. Measured on the Singapore map fetched that morning: 8,364 km kept, **5,119 km of independent footways, paths, stairs and pedestrian streets thrown away (+61%)**. The engine already has a tested walkable network that the app never asks for. **Decision: two networks chosen per study on the pin screen — *Streets for vehicles* (default) and *Everything walkable* — not a tick that adds lanes to the vehicular one**, because a mixed network describes neither movement (cars cannot use a calle, nobody walks a motorway). Six fixes to the walkable rules before it is fit for those cities: sidewalks and crossings drawn as their own lines stay out (598 km in Singapore — they triple a street and reward the best-mapped district); main trunk roads stay in unless walking is forbidden (today's rule would delete Aoyama-dori, EDSA and 276 km of Singapore); shared cycle-and-foot paths come in (820 km); "private" is judged by foot access, not by whether cars are allowed; station and mall interiors stay out for now; and the automatic gap-closing shrinks from 12 m to 3 m, because at 12 m it would weld a dead-end calle to the far bank of a canal. **Squares are through spaces (owner, 20 Sep: "trafalgar square appears as a void but in reality it is an important through space").** Checked in the London map on the mini: mappers drew 17 pedestrian lines and 49 footways ACROSS Trafalgar Square, plus 15 flights of steps — all discarded today with the rest, which is the void. The walkable network keeps every drawn path; where a square's entrances are not joined by drawn paths, each is joined to the nearest drawn path, or to the square's centre when it has none — never a line where a mapped one already serves. One thing IS missing from the download: squares drawn as relations (the big ones with fountains — 81 of Venice's 667, 84 of Barcelona's 369, 102 of Shibuya–Shinjuku's 391); the download gains them, and regions already on a device get a small top-up rather than a re-download. **Venice, all of it (owner, 20 Sep: "shouldn't we drill down and really get all the fine grained parts"):** measured — 260 km of walkable line, and the passages under buildings (645), bridge decks (1,406), flights of steps (1,135), dead-end calli and 560 of 614 squares come through complete. The big hole is the engine's rule of keeping only the largest connected piece: it would **delete a quarter of Venice — Giudecca, Murano, San Giorgio Maggiore** — so the walkable network keeps every island, each analysed within itself (on foot they are separate systems; gondola traghetti and vaporetti stay out — owner: "they are not distinctly spatial affordances"). 54 small courts with no drawn line get their entrances joined. A walkable study lives beside the vehicular one at the same pin (its folder gains `_ped`; existing studies, transfers and synced pins are untouched), and **Re-run → Run as walkable network…** gives any existing study its second reading without touching the first. Every screen, atlas page and export says which network it is. Expect a dense core to double its segments — the size verdict must say so before the run. No analysis code changes; the vehicular network is proven byte-identical before and after. Target build 40. Full brief: `docs/pedestrian-network-2026-09-20.md`. |

---

## Part 2 — Known limitations (L1-L7 raised at build 25; L3-L7 closed 2026-09-03)

| # | Limitation | Plain English |
|---|---|---|
| L1 | **Every study run on build 24 or earlier has wrong finite-radius numbers** | The engine fix shipped in build 25, but any study already on your device was computed the old way and needs re-running. Rn results are unaffected. Owner decision 2026-08-27: mark them. The next build stamps every saved study with the engine that computed it, shows "re-run needed" on old ones in the library, and offers a one-tap re-run when you open one. How much does it matter? On Alabang the overall pattern survives — the ranking of streets correlates 0.96–0.98 with the old one — but the **foreground network moves**: of the top 10% of streets by NACH, **19% are different at R400, 16% at R800, 13% at R1200**. About one street in six changes in or out of the foreground at the pedestrian radii. At Rn the map is essentially unchanged. |
| L2 | **The engine is now a port of GPL-licensed code, and the licence question is open** | To match depthmapX exactly, the analysis follows its source closely enough that the file says so. depthmapX is GPLv3. This is a decision for you, not a technical problem — see methods-spec §0.3. The recommendation is to write to Tasos Varoudis, who has maintained depthmapX since 2011 and holds copyright on most of the library, explain what the app is, and ask. It costs nothing and it is the courteous thing to do given how much this project owes him. |
| L3 | **DONE 2026-09-03** — corrections travel with the export | The bundle now carries corrections.json (the same file the app replays), cleaning_marks.json, and a REPRODUCE.txt that names every file and gives the exact command to run the study again, including the corrections flag. A reviewer holding the zip can reproduce the study rather than merely read that it was corrected. |
| L4 | **DONE 2026-09-03** — gates live only in the cleanup stage | Gate placement is gone from the results screen, along with the re-run it triggered there; gates are placed where the network is edited, and the results screen is for reading numbers. Existing gates still draw on the map. |
| L5 | **DONE 2026-09-03** — routes trace on reopened studies | Routing reads the cleaned segment map and never the analysis, so a study opened from the library rebuilds its graph on the first tap of the route or depth tool — a load and a clean, seconds, not another run. Guarded: if the cached map is for a different pin the app says so rather than tracing confident nonsense on someone else's network. |
| L6 | **DONE 2026-09-03** — stranded fragments are shown before the analysis | The topology close drops every component but the largest. The engine now reports what it dropped, with geometry and total length, and the cleanup stage says so plainly — how many fragments, how many kilometres, and to open Inspect / edit to link any that are gaps in the map rather than genuine islands. |
| L7 | **DONE 2026-09-03** — keep a roundabout the cleaning would collapse | A sixth correction tool. Not an undo of geometry, which would be fragile: the network is rebuilt from the extract on every run, so the correction simply tells the rule to spare that roundabout, and it replays like every other correction and travels in the export. Tested: the correction spares the ring, and one placed elsewhere leaves it collapsed. |
