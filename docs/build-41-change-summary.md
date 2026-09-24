# Build 41 change summary — DRAFT

For your review before anything is cut or uploaded. This does not authorise a
build — it is the plain-language account the standing rule asks for first.
**Draft of 24 September 2026**, written as round 41's work reached step 3c;
the design for natural boundaries (P27) is not part of it and nothing of it
is built.

## NAIN changes, NACH does not — read this first

By your ruling of 24 September, **NAIN now follows the paper**: Hillier &
Yang, *Normalising least angle choice in Depthmap*, JOSS 3(2) 2012,
Appendix 2, equation 3 — **NAIN = (NC + 2)^1.2 / TD**. Up to build 40 the app
used NC^1.2 / (TD + 2), the QGIS Space Syntax Toolkit's convention, chosen in
August when the paper could not be found.

**What that means for your maps:** NAIN maps change at short radii. On your
Alabang walkable study, **32% of streets change colour at R400**, 9.6% at
R800, 4.7% at R1200, **under 2% at R2000, and none at Rn**. The strongest
streets mostly stay strong (77.5% of the top tenth are the same at R400, 98.5%
at R2000). **NACH does not change at all**: the paper's NACH formula is
exactly what the app has always computed.

- **Studies already on your devices** are updated the first time you open
  them — from their own stored node counts and total depths, with no re-run
  and no network. The result is exactly what a fresh run would give (checked
  value for value on four studies). A brief "Updating NAIN…" appears once.
- **A street that reaches nothing at a radius** (it stands alone within it)
  has no NAIN there: it is left out of the legend's ranges and shown blank in
  exported tables. Before, it was given a small number. These are rare and
  almost all isolated fragments at R400.
- **The legend, the printed atlas and the picture export name the formula**
  under every NAIN map, and the bundle's REPRODUCE.txt explains it.
- **Exported tables carry the other two conventions too**, for comparison
  with other tools: `NAIN_tk` (the Toolkit's, which equals your old NAIN
  exactly) and `NAIN_mt` (the paper's main text, NC^1.2 / TD).

## The screens use the width on a tablet or a Mac

Below 700 points wide (a phone) nothing changes. Wider, the Library fills the
window with as many columns as fit; Regions shows a map of every downloaded
region beside the list; Region download puts the map beside its controls;
Onboarding and Credits read in two columns. The phone's first-run page now
scrolls on a small screen instead of running off it.

## A legend with values

The results screen shows the printed atlas's legend: seven colour classes,
each with its value range and number of streets — computed by the same code
as the atlas, so the screen and a printed page can never disagree. The
cleanup report has its own button; on a tablet or Mac it could not be opened
at all before.

## Search for a street, a square or a place

On the pin and area-download screens. Street and square names from the maps
already on your device come first, offline, and nothing leaves the device.
Below them, Apple's map search, for places not downloaded yet — the only part
that leaves the device: what you type, and the area the map is showing, go to
Apple. The privacy policy says so (and now also mentions the Mac's once-a-day
update check). **The policy is not yet published anywhere** — App Store
Connect has no privacy URL set.

## Walkable studies: radii up to 2 km, and whole regions

- **Every walkable study now uses radii of 2 km or less, and no Rn.** The pin
  screen hides larger radii for a walkable study. Recomputing an older
  walkable study that had more says exactly what it will drop before it runs.
  Vehicular studies are unchanged.
- **Analyse a whole region, walkable.** On the Regions page, *Analyse this
  region — walkable, up to 2 km*: every street in the region is analysed, and
  streets within the largest radius of the region's edge are shown faded,
  because part of their catchment is beyond the map. **A large region takes a
  while:** the Paris region (about 220,000 streets) took about 12 minutes on
  the Mac mini, most of it cleaning; a phone takes longer. The dialog says so
  before it runs.
- **Squares now reach walkable studies built from downloaded regions.** A
  build-40 bug dropped the squares that *Update squares* adds. **Walkable
  studies you already built from a region need a re-run to gain them.**

## Smaller fixes

`asc-status.py` shows App Store Connect times in your own time zone; the
oracle rig runs walkable networks and checks NAIN; `ss-cli --region-box` no
longer needs `--study-m`.

## Ship gate (not yet run)

Build 41 needs: the engine libraries rebuilt (the engine's NAIN and region
code changed); the full test gate; a device run of Apple's search (never yet
exercised — nothing has been built); your approval of this summary.
