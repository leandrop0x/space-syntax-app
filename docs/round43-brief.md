# Round 43 — brief

**Written for the coding session that implements it.** Build 43 shipped on 2
October (TestFlight 43 VALID; Mac `mac-43` published). Round 42's record:
`docs/round42-brief.md`. Target: build 44. No build is cut without a change
summary and the owner's approval.

**Rules that do not bend:**
- **Never compete with PlaceWright** (owner, 2 Oct). Every heavy command
  (`ss-cli`, `cargo test`/`build`, `flutter test`, the proof scripts, builds)
  runs prefixed with `taskpolicy -b`, which keeps it on the efficiency cores;
  child processes inherit it. Slow by design. Where only the slowdown fails a
  test, use `flutter test --ignore-timeouts`; never weaken a test.
- Anything that touches `core/` proves the outputs byte-identical to `main`'s
  `ss-cli` unless the step says exactly what may change. `analyze.rs` is not
  touched.
- `pubspec.yaml` is not bumped. Nothing is built, installed, uploaded or
  published. Never drive the app GUI; never read the owner's app folder in a
  test or a gate.
- Work in `~/dev/ssa-round43` on branch `round43`, never on `main`. Work from
  the `~/Dropbox/…` path, never `/Volumes/…` (Xcode fails on its spaces).
  When instructions conflict, stop and ask; if a permission is denied, stop
  and say so.

---

## Step 1 — four small fixes left over from rounds 41–42

1. **The cleanup markers come out the same every run.** `cleaning_marks.json`
   holds the same set of marks run to run, but in a different order each time
   (HashMap iteration; the architect's round-42 step-2 proof: three runs of
   `main` on Venice, three orders). Write the marks in a fixed order (sort by a
   stable key — position, then kind). **Proof:** against a fresh `main` build,
   every other output file byte-identical (vehicular Singapore and
   Barcelona-with-relations via `vehicular_proof.sh`, walkable Venice and
   Barcelona); `cleaning_marks.json` equal to `main`'s **as a set**, and now
   **byte-identical between two branch runs**. Add `cleaning_marks.json` to the
   determinism check in `tools/architect/vehicular_proof.sh` only if it stays a
   reviewer's tool — say so in the report; do not change other files there.
2. **The pin screen's size estimate knows about the motorway switch.** With
   *Leave out motorways, expressways, tollways* on, the estimate counts only
   the ways the engine keeps. Mirror the engine's rule (`is_motorway_like` in
   `osm.rs`) in Dart, and add a test that runs the same list of tag
   combinations through both and gets the same answers.
3. **The cleanup report names what the switch left out.** When the switch is
   on, the report gains one short section: how many km were left out, and the
   largest roads by name (top 10). Nothing changes when it is off (prove the
   report and the cleaning log byte-identical with it off).
4. **A street with no NAIN value is drawn in neutral grey**, not in the lowest
   colour (round 41, step 3c: since the owner ruled "no value" for a street
   that reaches nothing at a radius, it reads as "least integrated" on the map
   and the atlas). On screen and in the printed atlas: a grey "no value"
   swatch in the legend, with its count, when there are any. The seven classes
   and their ranges are unchanged.

**Report** in `docs/round43-step1.md`: what changed, the proofs, the tests
(gate: `flutter analyze` clean, the app suite three times, `cargo test`
native and on the Intel slice — all at background priority). Commit, push
`round43`, stop.

## Step 2 — the atlas's foreground follows the slider, and a "Foreground only" atlas

**Owner, 2 Oct:** *"can we be able to adjust what counts as foreground? i
notice its nailed to 1.35 nach - since we can manipulate the values considered
as foreground - can we just select the setting from the slider"*, and *"to
also reduce the atlas compilation"*.

**Audited:** the results screen's *Foreground network* filter (issue #13;
`results_screen.dart` `threshold`, `persistent`, `_thresholdMask`) lets the
analyst pick the measure and the value, and by default requires the street to
clear it at every radius. The printed atlas ignores it: its foreground pages
use a fixed `foregroundNachThreshold = 1.35` on NACH (`atlas_pdf.dart`; the
owner's request of 28 Aug, the middle of the literature's 1.3–1.4 band).

**Do:**
1. **The atlas uses the slider's setting when the filter is on** — the same
   measure, the same value, the same "at every radius" choice (the same mask
   as `_thresholdMask`, so screen and print cannot disagree). With the filter
   off, the atlas keeps NACH ≥ 1.35. The atlas sheet (`atlas_options.dart`)
   says which it will print, e.g. *"Foreground: NACH ≥ 1.42 at every radius —
   from your slider"* or *"… NACH ≥ 1.35 (default)"*; page titles, the
   legend text and `REPRODUCE.txt` name the measure, the value and the rule.
2. **"Foreground only"** in the atlas sheet: cover, legend and the foreground
   pages only, without the measure-by-radius map pages. `atlasPageCount` and
   `atlasEstimatedBytes` cover it so the sheet's page and size estimate stay
   honest.

**Tests:** the atlas's foreground set equals `_thresholdMask` for the same
setting (measure, value, every radius on and off); the default is NACH 1.35
when the filter is off; *Foreground only* gives the page count the formula
says; an atlas made with the filter off and *Foreground only* off is unchanged
from build 43 (same page list, same foreground set).

App only (`app/lib`, `app/test`); no engine change. Report in
`docs/round43-step2.md`, commit, push `round43`, stop.
