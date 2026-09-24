# Round 41 — step 5: report (P29, the onboarding tutorial)

**Branch `round41`.** Brief: "Step 5 — the onboarding tutorial (P29), for
build 41" and "OWNER'S RULINGS, 24 Sep — the onboarding tutorial" in
`docs/review-round-2026-09-24.md`. The spec is
`docs/onboarding-tutorial-design-2026-09-24.md` §3–4. The card text is
`docs/onboarding-cards-draft.md`, approved provisionally by the owner, used as
written. Written 24 September 2026 by the coder window.

Nothing was built, installed, uploaded or published. The GUI was never opened,
and the owner's app folder was never read. `core/`, `app/ios`, `app/macos` and
`analyze.rs` are untouched (its diff against `main` still hashes to
`1703d18b8469`, the NAIN change only). `pubspec.yaml` gains only its assets
entries; the version is not bumped.

---

## 1. The two samples

**Made headless, by the app's own pipeline.** The generator is
`app/tool/samples/make_samples_test.dart`, a Flutter test kept outside
`test/`, so the suite never runs it. It runs the same `StudyRun` a pin study
runs through. The settings are walkable, study 800 m, R400 + R800, no Rn,
and private roads included (the pin screen's default).

| sample | pin | input | segments analysed | in study | zip |
|---|---|---|---|---|---|
| **Intramuros** | 14.5908, 120.9762 (the owner's study pin) | the published Manila cells (`ss-extracts/cells`, Geofabrik, 21 Aug), assembled by the app's own `regionCellsForBox` → `cellsToExtractJson`, **then cut to the study's fetch box** | 4,374 | 1,195 | **1,686,323 bytes** |
| **Ciutat Vella** | 41.3826, 2.1771 | `~/dev/ssa-walkable-data/barcelona.json` cut to the same fetch box | 5,290 | 1,555 | **2,670,580 bytes** |

**The Ciutat Vella pin is confirmed by name.** It is 21 m from Plaça de Sant
Jaume's own ways. Carrer de la Ciutat, Carrer de Ferran, Carrer de Jaume I
and Carrer del Bisbe are all within 40 m.

**Intramuros: the whole-tile version, and why it isn't shipped.** The app's
own assembly takes two whole 0.05° tiles (44,406 nodes, 15,594 ways). That
made **19,264 segments and a 6,753,006-byte zip**, over the 3 MB limit, so I
stopped and reported. The architect ruled the cut: every way with a node
inside the 1.6 km fetch box, kept whole, as an OpenStreetMap bbox query
returns it. The same cut is used for Ciutat Vella.

**The identity check.** Cut against whole tiles:
- the same **1,195** in-study segments, by geometry;
- **0 of 11,950** in-study values differing (NC, TD, CH, NACH and NAIN at
  R400 and R800).

It was measured once when the choice was put, and again from the finished
generator's own outputs. An in-study value cannot see beyond study radius +
largest radius (brief note 8).

**To re-run the comparison.** The generator still builds the whole-tile
version:
```
cd app
SAMPLES_OUT=/tmp/cut   flutter test tool/samples/make_samples_test.dart
SAMPLES_OUT=/tmp/whole INTRAMUROS_WHOLE_TILES=1 flutter test tool/samples/make_samples_test.dart
```
With `SAMPLES_OUT` set, it writes there instead of the assets and copies each
`engine_out.json` beside its zip. The zip size varies by a few bytes between
runs, because the transfer marker carries its export time.

**NAIN is the paper's in both.** The generator checks every value against
(NC + 2)^1.2 / TD: **8,748** in Intramuros and **10,579** in Ciutat Vella,
every one within 1e-5 relative. The engine library it ran is this branch's
(`core/` is unchanged since the NAIN commit, and the library's strings carry
the formula).

**What each zip holds.** A normal study transfer (`transfer.dart`'s format),
plus:
- `sample_map.json`: the map it was computed on, so card 2's depth tool
  works offline, without the analyst's shared map cache;
- `sample.json`: what it is, the pin, the map's source and timestamp, how it
  was cut, and the ODbL credit.

The results screen already prints "Map data (c) OpenStreetMap contributors
ODbL" on every map. The sample chooser prints it too.

**How much the app grows.** Assets: 1,686,323 + 2,670,580 (samples) + 8,940
(`cards.json`) = **4,365,843 bytes**. The zips are already compressed, so an
IPA will not shrink them. App code: 1,472 lines in five new files, and +551 / -78 lines in existing ones; plus the tests (770) and the generator (307), which do not ship.

## 2. Where a sample lives, and the sync fix

**Its own id.** A sample is installed as `studies/sample_<slug>_ped`, never
under the folder its pin would give (`14.5908_120.9762_ped`). The owner may
have a walkable Intramuros study at that very pin.
`transfer.dart` gains `importSampleStudy`. It uses the same unpacking as
AirDrop's import, but into a named folder. It unpacks into a dot-folder
first, then renames it into place. **It refuses, touching nothing, if the
folder exists.** An installed sample is reused, never re-extracted over.

**The architect's catch: `syncStudies` would have published samples.**
Fixed in one place that every push goes through:
- `studySyncs(docs, id)` in `study_store.dart` is false for a `sample_` id,
  for a dot-folder, and for the tutorial's own study while it is held
  (below).
- `localStudy()` returns nothing for such a study. That covers all four push
  paths: the Library's sync, the run's save, corrections, and renames.
- `CloudSync.push` refuses those ids outright.
- `syncStudies` never rebuilds a `sample_` or dot id from the cloud. It never
  writes a newer remote copy over a held study.
- `listStudies` and the Regions screen's pin list skip dot-folders. Those two
  and `syncStudies` are the only code that walks `studies/`.

**Samples never sync, kept or not.** Every device has them bundled. A kept
sample stays in this device's Library. Reopened from the Library, it traces
routes on its own map: `prepareRouting` gained `mapPath`.

**The tutorial's own study (the location path)** is marked `tutorial_hold`
in its `meta.json` the moment the run is claimed, so it stays off iCloud.
*Keep this study*, *Drop your own pin* and *Skip tutorial* release it: it
becomes an ordinary study and syncs. *Delete it* removes the folder, which
never left the device.

## 3. The tutorial

**Cards are data.** `app/assets/onboarding/cards.json` holds 12 cards:
- the welcome card;
- cards 1–10;
- the deformed wheel, `"optional": true`.

Every card is `"approved": "provisional"`. Each carries its id, title, body,
source, question, the control it points at (`map`, `depth`, `measures`,
`legend`, `satellite`, `radii`), and what the screen shows. The draft's three
open choices stay as drafted: no dual city, no NACH shop levels, no *Social
Logic of Space* credit. The draft's bold marks are dropped; the words are
the same, and a test checks every body and question against the draft file.

**Entry.**
- First run opens the tutorial in place of the old one-screen onboarding.
  That screen's words are now card 0, held equal to the built-in words by a
  test.
- *Skip tutorial* there goes straight to the pin screen, as before.
- The existing `Documents/onboarded` flag is written on finishing or
  skipping, so anyone who already has it is never interrupted.
- It is re-openable from Credits (*Tutorial*, top right).

**Location.** One sentence before the system prompt, in the policy's words:
*"The tutorial runs on the streets around you. Your location stays on this
device; the map around it is downloaded, as for any study."* Then
`currentLatLon()`.
- **Granted:** the normal `acquireExtract` runs, then a normal walkable pin
  study through `StudyRun` and the real progress screen, with card 1 taught
  on it while the map comes in. When the run finishes, the progress screen
  hands over to the results with the guided layer. `PipelineScreen` gained
  an optional `banner` and an `onFinished`; without them it behaves as
  before.
- **Declined, no fix, download failed, or the engine busy:** the sample
  chooser, with the reason in plain words.
- **A walkable study of the analyst's already exists at that spot:** it is
  opened read-only for the tutorial if it has R400 and R800. *Delete it* is
  hidden, and the study is never changed. Otherwise the tutorial goes to the
  samples and says why. It never runs over a study.

**The guided layer** sits on the real results screen, in both layouts:
- one card at a time;
- an outline round the real control;
- Next, Back and *Skip tutorial* on every card.

Card by card:
- **Cards 1 and 3** draw the streets uncoloured, so the colours cannot give
  the answer away.
- **Card 1's tap** is remembered. The street is outlined on cards 2 and 4,
  and card 4 states its NAIN R400 value and colour class.
- **Card 2** runs the depth tool from that street.
- **Card 6** sets the satellite on the existing strength control and offers
  one button that switches NACH and NAIN. There is no side-by-side view.
- **Card 7** outlines, in white, the in-study streets in the top class of
  both NACH R400 and NAIN R400, by the legend's quantile code.
- **The last card** has *Keep this study*, *Delete it* and *Drop your own
  pin*, with *One more idea* (the deformed wheel) beside them.

**One change outside the tutorial, needed by it.** The route and depth
buttons existed only in the phone's bottom bar, so on iPad and Mac the depth
tool could not be reached, and card 2 had nothing to point at. The wide
sidebar now has a *Trace* row with both buttons and the route line.

**Privacy policy** (`docs/play/privacy-policy.md`, edited, not published).
The location paragraph now covers starting the tutorial from where you are.
It says the tutorial runs on a bundled sample if you decline. The map-request
paragraph now names the tutorial as well as the location button.

## 4. Tests

`test/tutorial_test.dart`: 24 tests.
- the cards are the approved draft, as data (12 cards, all provisional, the
  wheel optional); card 0 equals the old screen's words;
- every card's control exists at 390 × 844 and at 1600 × 1000;
- Next, Back and the outline, at both widths; *Skip tutorial* from any card;
- a first run opens it; skipping writes the flag; a fresh Library does not
  open it again; keeping, deleting and skipping each write the flag;
- it re-opens from Credits;
- location declined → the samples, saying why; a failed download → the
  samples, saying why;
- card 1 takes a real tap on the map as the guess; the guess reaches card 4
  with its value and class;
- **card 7 equals `AtlasData`'s top classes**, segment for segment, at R400
  and R800, and is non-empty;
- **no overflow at 390 × 844 with text at 1.3**, on every card, the end card
  and the optional card, and on the flow's pages;
- both zips are under 3 MB and are finished walkable studies (R400/R800, no
  Rn, the NAIN formula stamped, the OSM credit);
- **a sample never overwrites a study**: the analyst's own
  `14.5908_120.9762_ped` is untouched, a reinstall changes nothing, the
  importer refuses an existing folder, and no work folder is left;
- *Delete it* removes a sample and nothing else;
- **iCloud**: samples, dot-folders and the held study are never pushed and
  never rebuilt from the cloud; a held study is not overwritten by a newer
  remote copy; a direct push of a sample is refused; an ordinary study still
  syncs; keeping releases the hold. `listStudies` skips a work folder;
- **card 2 on a sample, with the real engine**: `prepareRouting` on the
  sample's own map (no shared cache on disk), then depth from a street: no
  error, one depth per study segment, and the street itself at 0;
- nothing in the tutorial, its screen or the generator names an app folder.

## Gate

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **247 passed, 7 skipped, 0 failed**, three runs of
  three. Step 3c had 223; the 24 new tests are these.
- `results_screen.dart` is still `dart format`-clean. So are the new files.
  The other files I touched were not format-clean before this step, and I
  left their formatting alone.

## What I could not verify without a device

- **The location prompt itself**, and what iOS and macOS show. The
  declined, no-fix and failed paths are tested through a test seam, not
  through the real `geolocator`.
- **The granted path end to end**: a real location, a real download, the
  progress screen with card 1 on it, and the hand-over to the guided layer.
  Each piece is the existing pipeline or tested separately. The hand-over
  (`PipelineScreen.onFinished`) is not exercised by any test.
- **Real-device timing** of that first study. The design measured 1–4 s on
  the Mac for a study this size; a phone is untested.
- **How the cards read at real phone sizes and in landscape.** Overflow is
  tested at 390 × 844 with text at 1.3; nothing was looked at by eye.
- **The satellite on card 6.** Tiles do not load under test.

## Not done, or left as it was

- **If the app is killed mid-tutorial, or the analyst leaves the results
  screen with the back arrow,** the tutorial's own study stays in the Library,
  held off iCloud. The tutorial opens again on the next launch, because only
  finishing or skipping writes the flag. If it is run at the same spot, it
  picks that study up as its own and releases or deletes it at the end.
  Nothing else releases it; a Library-level release is not built.
- `docs/build-41-change-summary.md` is untouched, as instructed.
