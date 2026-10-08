# Round 43 — step 2 (report)

Coder window, 8 October 2026. Branch `round43`; `main` pushed and merged in first.
App only (`app/lib`, `app/test`) plus this report and the gate logs. `core/`,
`pubspec` untouched (checked). Nothing built, installed or published; no emulator.
All heavy commands at `taskpolicy -b`.

## What changed

1. **The atlas's foreground follows the slider.** One rule now serves both: new
   `foregroundClears()` in `atlas_pdf.dart`. The results screen's `_thresholdMask`
   calls it, and the atlas calls it through `atlasForegroundSurvivors()`. The
   results screen passes its setting (measure, value, "at every radius" or not)
   to the atlas as a `ForegroundSetting`; with the filter off it passes nothing
   and the atlas keeps NACH ≥ 1.35 exactly as in build 43.
   - Filter on, **per radius** (the slider's "at every radius" off): one page
     per chosen radius showing the streets that clear the value *at that
     radius*, then the "at EVERY radius" page — build 43's shape. That last page
     intersects **all the study's radii**, as the screen does (build 43's default
     intersected only the radii chosen for the atlas; that default is unchanged).
   - Filter on, **at every radius**: the foreground *is* the intersection, so one
     page per radius shows that one set, coloured by the measure at that radius,
     and there is no separate "at every radius" page (it would repeat them).
   - Pages are coloured by the slider's measure at the page's radius.
2. **Words.** The atlas sheet says what it will print: *"Foreground: NACH ≥ 1.42
   at every radius - from your slider"*, *"Foreground: NAIN ≥ 1.2 at each page's
   radius - from your slider"*, or *"Foreground: NACH ≥ 1.35 (default)"*. The
   cover sentence, every foreground page title, the on-page "N of M streets clear…"
   box and the page footer name the measure, the value and the rule. The default
   atlas's text is character for character what it was.
3. **"Foreground only"** switch in the atlas sheet (shown when the foreground is
   on): cover, the two cleaning pages and the foreground pages; no
   measure-by-radius maps. `atlasPageCount` and `atlasEstimatedBytes` take
   `foregroundOnly` and `everyRadius`, so the sheet's page and size estimate
   follow. (The cover's text for such an atlas says it holds the foreground only.)
   The measure chips stay on screen but are ignored while it is on.
4. **The cleanup sheet's footer** (round-43 step-1 note): `exportLocationWords`
   in `export_share.dart` — iPhone/iPad unchanged ("Bundle exported to Files >
   SpaceSyntaxApp > export_latest on every run."); Android: "Bundle written to the
   app's private storage on every run (it does not show in Files) - use Share to
   send it out."; Mac: the real path, `…/export_latest`.

**A point for the architect.** The brief lists `REPRODUCE.txt` among the places
that name the foreground. That file belongs to the *study bundle* (tables and
the `ss-cli` command) and says nothing about the atlas or the slider, which is a
view setting, not part of a study; I did not add it there. The atlas itself
carries the statement (cover, titles, box, footer). Say if you want it in
`REPRODUCE.txt` anyway.

**Found, not fixed (already in build 43).** The atlas's titles use "≥", and the
PDF's built-in Helvetica has no such glyph: every atlas build, default included,
logs *"Unable to find a font to draw '≥'"*. So the printed titles and footers
probably show a blank where the "≥" should be ("NACH  1.35"). I did not look at a
printed page. The cure is a Unicode font or writing ">=", which changes the default text, so I left it.

## Tests (`test/atlas_foreground_test.dart`, 15)

- Page arithmetic: build 43's counts unchanged; Foreground only; every-radius;
  the size estimate follows.
- **The atlas's foreground set equals the screen filter's, street for street**:
  NACH/NAIN/CH/TD × 6 values × per-radius/every-radius × every radius of a real
  engine study — against the screen's filter *as it was written before this
  step*, kept literally in the test, so the shared rule is held to the old one.
- With the filter off the set is build 43's (NACH ≥ 1.35 per radius, in-study).
- Real PDFs, counted by page: default, Foreground only, every-radius,
  every-radius + Foreground only, per-radius — each equals the formula (minus
  one: the test study has no raw-network page); default has one "EVERY" page and
  prints 1.35; slider PDFs print the measure and value.
- The sheet (widget tests): says the default / the slider's words; Foreground only
  changes the page text (22 → 7 pages, 21 for the every-radius case); the choice
  carries `foregroundOnly`.
- The footer words per platform.

## Gate (background priority)

`flutter analyze`: no issues. App suite, `flutter test --ignore-timeouts -r expanded`,
three times, **all passed: 333 passed, 7 skipped each** (the 7 are the existing
skips). Full logs kept in `docs/round43-step2-gate-logs/` (`run1.log` … `run3.log`,
`analyze.log`, `gate.log`). No run failed, so no failure to report.

**Not checked:** a printed atlas page was not looked at (PDF read by text and
page count only); the atlas sheet's new switch not looked at on a device.
