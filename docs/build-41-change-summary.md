# Build 41 change summary — for your approval

For your review before anything is cut or uploaded. This does not authorise a
build: it is the plain-language account the standing rule asks for first.
**25 September 2026**, written after round 41's steps 0–6, each reviewed and
accepted by the architect (`docs/review-round-2026-09-24.md`). Every number
below comes from those reviews or the measurements they checked.

**Nothing of build 41 has been built or run on a device yet.** Everything
below was tested on the Mac mini: the engine's own tests, and the app's test
suite (249 tests passing, three runs of three).

---

## 1. NAIN changes, NACH does not — read this first

By your ruling of 24 September, **NAIN now follows the paper**: Hillier &
Yang, *Normalising least angle choice in Depthmap*, JOSS 3(2) 2012,
Appendix 2, equation 3 — **NAIN = (NC + 2)^1.2 / TD**. Up to build 40 the app
used NC^1.2 / (TD + 2), the QGIS Space Syntax Toolkit's convention. It was
chosen in August, when the paper could not be found.

**What that means for your maps:** NAIN maps change at short radii. On your
Alabang walkable study, **32% of streets change colour at R400**, 9.6% at
R800, 4.7% at R1200, **under 2% at R2000, and none at Rn**. The strongest
streets mostly stay strong: of the top tenth, 77.5% are the same at R400 and
98.5% at R2000. **NACH does not change at all**: the paper's NACH formula is
exactly what the app has always computed.

- **Studies already on your devices** are updated the first time you open
  them, from their own stored node counts and total depths. There is no
  re-run and no network. The result equals a fresh run exactly (checked value
  for value on four studies). A brief "Updating NAIN…" appears once.
- **A street that reaches nothing at a radius** (it stands alone within it)
  now has no NAIN there. It is left out of the legend and shown blank in
  exported tables; before, it was given a small number. You chose this. Such
  streets are rare, almost all isolated fragments at R400. They are still
  drawn in the lowest colour, and a neutral grey is noted for later.
- **The legend, the printed atlas and the picture export name the formula**
  under every NAIN map, and REPRODUCE.txt explains it.
- **Exported tables carry the other two conventions too**, for comparing with
  other tools. `NAIN_tk` is the Toolkit's, and equals your old NAIN exactly.
  `NAIN_mt` is the paper's main text, NC^1.2 / TD.

**Checked:** on Singapore and Barcelona, vehicular and walkable, every column
other than NAIN is identical to build 40's engine. The new NAIN equals the
formula applied to build 40's own node counts and depths. `NAIN_tk` equals
build 40's NAIN.

## 2. A tutorial for first-time users (new)

**What a new user sees.** On first launch, the one-page welcome is now the
first card of a tutorial. The tutorial offers a small study of their own
streets. It asks for location with one sentence first: *"The tutorial runs
on the streets around you. Your location stays on this device; the map
around it is downloaded, as for any study."* It then runs a walkable study,
800 m around them at radii 400 and 800 m, through the normal download and
progress screens.

Ten cards, from the papers, are taught on the real results screen, each
pointing at the real control it talks about:
- the whole network;
- angles, not metres;
- every trip is two things;
- integration (NAIN);
- choice (NACH);
- natural movement;
- the movement economy;
- scale;
- what this is and isn't;
- now your own study.

The deformed wheel is an optional extra card at the end. *Skip tutorial* is
on every card. It never opens by itself again once finished or skipped, and
it can be re-opened from Credits.

- **The card text is the architect's draft, which you approved
  provisionally** for all cards. Each card is marked "provisional" in its
  data file, and you can rewrite any of them later without touching code.
- **If location is declined, unavailable, or the map download fails,** the
  tutorial says why and runs on a sample instead.
- **Two sample studies come with the app:** Intramuros (1,686,323 bytes) and
  Barcelona's Ciutat Vella from Plaça de Sant Jaume (2,670,580 bytes). Both
  are walkable, 800 m, R400 and R800, made by the app's own pipeline and
  carrying the OpenStreetMap credit.
  - The Intramuros map was cut to the area a study this size downloads.
    Cutting changed none of its 11,950 in-study values; checked against the
    uncut map.
- **The app grows by about 4.4 MB** (4,365,843 bytes: the two samples and the
  card text).
- **A sample never lands on a study of yours.** It lives in its own folder,
  so your own walkable Intramuros study, if you have one, is never touched.
  Samples never go to iCloud: every device already has them.
- **The tutorial's own study stays off iCloud until you keep it.** At the end
  you choose *Keep this study*, *Delete it* or *Drop your own pin*. If the app
  is closed before the end, the study's Library card is marked *TUTORIAL — NOT
  KEPT* and offers the same *Keep this study* / *Delete it* (long-press).
- **The privacy policy text** now mentions the tutorial where it describes
  location. **It is still not published anywhere**: App Store Connect has no
  privacy URL set, and where to host it is your decision.

## 3. The screens use the width on a tablet or a Mac

Below 700 points wide (a phone) nothing changes. Wider:
- the Library fills the window with as many columns as fit;
- Regions shows the map beside the list;
- Region download puts the map beside its controls;
- the welcome page and Credits read in two columns.

The phone's welcome page now scrolls on a small screen instead of running
off it. The printed atlas is unchanged: its colour classes were checked
identical to build 40's on three of your studies (Alabang walkable, Manila
and Paris).

## 4. A legend with values

The results screen shows the printed atlas's legend: seven colour classes,
each with its value range and number of streets. It is computed by the same
code as the atlas, so the screen and a printed page cannot disagree.

## 5. Search for a street, a square or a place

On the pin and area-download screens:
- **First, street and square names from the maps already on your device.**
  These are searched offline, and nothing leaves the device.
- **Below them, Apple's map search,** for places not downloaded yet. This is
  the only part that leaves the device: what you type, and the area the map
  is showing, go to Apple. The privacy policy says so, and now also mentions
  the Mac's once-a-day update check.

## 6. Walkable studies: radii up to 2 km, and whole regions

- **Every walkable study now uses radii of 2 km or less, and no Rn.** The pin
  screen hides larger radii for a walkable study. Recomputing an older
  walkable study that had more says exactly what it will drop before it runs.
  Vehicular studies are unchanged.
- **Analyse a whole region, walkable.** On the Regions page: *Analyse this
  region — walkable, up to 2 km*. Every street in the region is analysed.
  Streets within the largest radius of the region's edge are shown faded,
  because part of their catchment lies beyond the map.
  - **A large region takes a while.** The Paris region, 219,101 streets, took
    **12 minutes** on the Mac mini, almost all of it cleaning the network
    before the analysis starts. A phone will take longer. The dialog says so
    before it runs.

## 7. Build-40 problems fixed on the way

- **The cleanup report could not be opened on an iPad or a Mac.** Its only
  entrance was the phone's legend. It now has its own button in both layouts.
- **The route and depth tools were missing on an iPad or a Mac.** They lived
  only in the phone's bottom bar. They are now in the wide sidebar too.
- **Squares were missing from walkable pin studies built from downloaded
  regions.** Build 40 dropped the squares that *Update squares* adds. On a
  Châtelet walkable study built that way, 326 squares now reach the map, and
  the walkable network grows from 42,056 to 43,070 segments.
  **Walkable studies you already built from a region need a re-run to gain
  their squares.** Vehicular studies are unaffected; checked identical.

## 8. Checked behind the scenes

- **The walkable network matches depthmapX**, the reference software. This
  check was owed since build 40. It was run on Venice and Barcelona's core,
  walkable, at R400, R800, R1200 and R2000: **8 of 8 agree**. Every street
  was matched, node counts exactly, and total depth and choice within 0.0001.
- **Vehicular results are unchanged** by everything this round except NAIN,
  on Singapore and Barcelona.
- Smaller:
  - `asc-status.py` shows App Store Connect times in your time zone;
  - the oracle rig runs walkable networks and checks NAIN;
  - `ss-cli --region-box` no longer needs `--study-m`.

## 9. What is NOT in build 41

- **The natural boundary (P27)**, the study region drawn by the street
  network itself. It is a reviewed and accepted design only, with your
  rulings recorded, and it is built in round 42.
- **A switch to leave motorways out of the vehicular network.** This is still
  your decision to make (the Paris Rn finding, where the Périphérique
  dominates).
- **Faster cleaning for whole-region studies (P30).** The Paris region still
  takes about 12 minutes.
- **Results syncing between devices.** You shelved it. iCloud still carries
  only a study's setup; *Send to another device* moves a finished study.

## 10. What nobody has checked on a device

None of these can be tested without a build on a phone, iPad or Mac:
- **the location prompt itself**, as iOS and macOS show it, for the tutorial;
- **the tutorial's hand-over from the progress screen** to its first card on
  the results screen (each side is tested, the hand-over between them is not);
- **Apple's search answers** — never yet exercised, including whether the
  Mac's sandbox lets the search out;
- **satellite imagery on tutorial card 6** (images do not load in tests);
- **phone timing**: of the tutorial's first study (1–4 s on the Mac for a
  study that size) and of a whole-region walkable study.

## Ship gate (not yet run)

Build 41 needs:
- the engine libraries rebuilt for iOS and Mac (the engine's NAIN and region
  code changed);
- the full test gate on the built libraries;
- a device run covering section 10;
- **your approval of this summary.**

Where to publish the privacy policy is a separate decision of yours, needed
before any App Store or Play submission.
