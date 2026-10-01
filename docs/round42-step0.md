# Round 42 — step 0: report (P32, a walkable copy at the walkable scale)

**Branch `round42`**, from `main` at `2148275`. Brief: `docs/round42-brief.md`,
step 0. App code and tests only: `core/`, native files, `app/assets` and
`pubspec.yaml` are untouched (0 files). Nothing built, installed or published;
the GUI was never driven and no app folder was read.

## The rule

`walkableStudyArea` (`study_store.dart`): **study_m = min(the carried study_m,
the largest radius left after the 2 km cap)**. With no radius at or under the
cap there is nothing to size by and the carried area stays. It is the pin
screen's own rule for a fresh study, now applied wherever settings are carried:

| path | before | now |
|---|---|---|
| Run as walkable (`runAsVariant`) | the vehicular study's `study_m` | the rule |
| walkable Recompute (`recomputeAll`, pin study) | the study's own `study_m` | the rule |
| walkable Move pin (`planMovedStudy`) | `study_m` and radii carried as they were | the rule, **and the 2 km / no-Rn cap it never had** |
| Run as vehicular from a walkable study | keeps what it has | unchanged |
| vehicular Recompute and Move pin | keep `study_m` | unchanged |
| region study (Recompute) | its box | unchanged (the rule is not applied when there is a box) |
| Add radii | same network | unchanged |

On a 10 km vehicular study with radii to R5000, the walkable copy now has
`study_m` 2,000 and downloads `fetchRadiusFor(2000, 2000)` = **4 km**, not 12.

## Move pin and the cap

`planMovedStudy` carried `meta['radii']` untouched, so moving one of build
40's walkable studies (radii to R5000, Rn) would have run it walkable at
R5000. It now caps the radii, sets `study_m` by the rule, and records
`droppedByWalkableCap` (from `walkableCapDrops`, the re-run sheet's own
function: `R5000`, `Rn`). Its `summary` names them: *"Walkable studies use
radii up to 2 km, without Rn, so R5000 and Rn are left out."*, plus the
area line. A moved walkable study's `meta.json` gets `include_rn: false`.
`hasRn` is read from `include_rn`, defaulting to true, because build 40
studies carry no such key and had Rn. If a walkable study had **no** radius
at or under 2 km, the plan's radii are empty and the pin screen opens with
its own defaults (it already ignores an empty list); I did not invent
radii for it.

## The confirmation

`confirmWalkableCap` gained an optional `studyM`. When the walkable area is
smaller than the carried one it adds the line, next to what the cap drops:
*"Walkable study: 2 km around the same pin (the vehicular study covers
10 km)."* For a recompute it reads *"(it covers now 5 km)"*. When the cap
drops nothing but the area still shrinks, the dialog opens on its own with
just that line (*"The walkable study covers less"*). When neither applies,
there is no dialog, as before. A region study passes no `studyM`, so it
never gets the line. Callers: the results screen's sheet and the Library's
sheet (both for Recompute and Run as walkable). Move pin's confirmation
(`plan.summary`) carries the same line.

## One related fix

After *Run as walkable* from the Library, the sibling's route tracing was
built with the **vehicular** study's radii. With the new, smaller area its
fetch radius would not match the sibling's own map and the depth tool would
have refused. It now uses the sibling's own radii.

## Tests (`test/walkable_scale_test.dart`, 15)

- The rule; the line present only when the area shrinks.
- Run as walkable on a 10,000 m study with radii to R5000: the sibling's
  `meta.json` has `study_m` 2,000, radii ≤ 2,000, no Rn, fetch radius 4,000;
  the vehicular study's own meta is untouched.
- Run as vehicular from a walkable study: `study_m` unchanged.
- Walkable Recompute of a `study_m` 5,000 study: 2,000, no Rn.
- Vehicular Recompute (10,000) and a region Recompute (5,000): unchanged.
- Move pin: walkable (5,000, radii to R5000) gives 2,000, radii ≤ 2,000, no
  Rn, drops named, area line in the summary, `include_rn: false` written;
  one already at the scale says nothing; vehicular is exactly as before.
- The dialog: both lines when both apply, the line on its own, nothing and
  no dialog when the area does not shrink, "it covers now" for a recompute,
  nothing for a region.
- Add radii still refuses a walkable radius over 2 km.

The engine tests run the real engine on `tools/fixtures-irregular.json` and
the Trafalgar cell; the map cache is the fixture claiming a 20 km fetch, so a
wrong rule shows in the study's `meta.json` rather than as a network call.

## Gate

`flutter analyze`: no issues. `flutter test` × 3: **264 passed, 7 skipped**
(was 249), three runs of three. I kept the formatting of files that were not
format-clean before this step as it was.

## Not verified

Nothing on a device: how the new dialog and the Move pin text read on a
phone, and the "opens at that scale" view, are what the tests and the
`meta.json` imply, not something anyone has looked at.
