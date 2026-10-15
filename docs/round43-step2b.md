# Round 43 — step 2b (report)

Coder window, 8 October 2026, on the architect's instructions (owner's rulings of
8 Oct). `main` pushed and merged first. App only (`app/lib`, `app/test`) plus this
report and the gate logs; `core/`, `app/android|ios|macos`, `pubspec` untouched
(checked against `318c62f`). Nothing built or published. Background priority.

## What changed

1. **No more 1.35.** `foregroundNachThreshold` and `ForegroundSetting.standard`
   are gone, and so is every "(default)" / "NACH ≥ 1.35" wording in the sheet,
   cover, legend, footer and comments (`grep 1.35` in `app/lib` now finds only
   unrelated line heights). With the results screen's Foreground filter **off**
   the atlas prints **no foreground pages**:
   - `buildAtlasPdf` with no setting builds no foreground section, and
     "foreground only" is ignored (nothing to print); the cover says nothing
     about a foreground network.
   - The atlas sheet shows "Foreground only" **greyed** (it cannot be switched on),
     with the line *"Switch on the Foreground filter on the results screen to add
     foreground pages."*; the "Foreground network" tick is not offered; Build
     carries `foreground: false`. The default measures/radii trimming no longer
     budgets for foreground pages that will not exist.
   - `atlasPageCount` / `atlasEstimatedBytes`: `foreground` false → no foreground
     pages, `foregroundOnly` ignored.
   With the filter **on**, nothing changes from step 2 (page lists, sets and
   words; `fromSlider` was dropped from `ForegroundSetting` since a setting now
   always comes from the slider).
2. **">=" in every atlas PDF string** (new `ForegroundSetting.pdfRule`; the screen
   and the atlas *sheet* keep "≥"). A test confirms the built PDF contains no
   U+2265.
3. **Font-warning guard.** `buildAtlasPdf` has a test-only `inProcess` flag so the
   PDF is built on the test's own isolate, where its output can be captured.
   `atlas_foreground_test.dart` builds a full atlas — filter on, every measure and
   radius, per-radius foreground pages and the "at EVERY radius" page, the
   every-radius variant, the as-mapped and after-cleaning pages (a raw-network file
   is supplied), a region atlas with the motorway note — capturing `print` and
   `debugPrint`, and **fails on any "Unable to find a font" line, and on any other
   unexpected library output**. A companion test draws a "≥" through the same
   capture and requires the warning to appear, so a clean run cannot be a blind
   detector. The only PDF-library output allowed is "Helvetica / Helvetica-Bold has
   no Unicode support": that is a notice the library prints whenever it creates its
   built-in font (an `assert` in `type1_font.dart`), whatever the text; it is not
   about a character.

## Tests (`test/atlas_foreground_test.dart`, now 20)

Filter off: page count equals the formula (checked on real PDFs: no "Foreground" or
"EVERY" page, no 1.35) and "foreground only" is ignored; the sheet shows the line,
no "Foreground network" tick, Foreground only greyed (`onChanged` null), 18 pages for
five measures × three radii, and Build carries no foreground. Filter on: the same
page list as step 2 for per-radius, every-radius, and each with Foreground only
(sheet counts 22 / 21 / 7 and real PDFs by page); the atlas's foreground set equals
the screen filter's, street for street (unchanged from step 2).

## Gate (background priority)

`flutter analyze`: no issues. App suite, `flutter test --ignore-timeouts -r expanded`,
three times, **all passed: 338 passed, 7 skipped each**. Full logs in
`docs/round43-step2b-gate-logs/`. No run failed. (Run 1 took 23 minutes against
4 for runs 2–3 — the Mac was busy; nothing failed or timed out.)

**Not checked:** a printed atlas page was not looked at (PDF text and page count
only); the sheet's greyed state not seen on a device.
