# Round 42 — brief

**Written for the coding session that implements it.** Build 41 shipped on 25
September (TestFlight 41 VALID; Mac `mac-41` published). Round 42 carries the
natural boundary (P27, `docs/boundary-design-2026-09.md`, accepted with the
owner's rulings) — its steps are written after step 0. Target: build 42. No
build is cut without a change summary and the owner's approval.

**Rules that do not bend:** `core/` is not touched unless a step says so, and
then the vehicular output is proved byte-identical to `main`'s `ss-cli`.
`pubspec.yaml` is not bumped. Nothing is built, installed, uploaded or
published. Never drive the app GUI; never read the owner's app folder in a
test or a gate. Work in the worktree and branch named in your paste, never on
`main`. When instructions conflict, stop and ask.

---

## Step 0 — a walkable copy at the walkable scale (P32)

**Owner, 1 Oct:** *"rerunning a vehicle map for pedestrian keeps the heavily
zoomed out view — shouldnt we fork a separate map / file / pin so that we can
review the pedestrian graph separately and more finely than the vehicular
graph"*. **Ruled: automatic** (the architect's option a).

**Audited:** *Run as walkable network…* already makes a separate study (its
own `_ped` id, folder, Library card and iCloud key; the vehicular study is
untouched). What is wrong is what it carries over. `runAsVariant`
(`rerun.dart`) caps the radii at 2 km but takes `study_m` from the vehicular
study's `meta.json` through `_paramsFromMeta`. The pin screen's rule for a
fresh study is `studyM = rmax` (`pin_screen.dart`, *"map = 2 × Rmax; results
valid within Rmax"*), so a fresh walkable study covers at most 2 km. On the
owner's own studies (read-only): Barcelona and Venice vehicular have
`study_m` **10,000** with radii to R5000 — their walkable copy would keep the
10 km area, download `fetchRadiusFor(2000, 10000)` = **12 km** of walkable
streets around the pin, and open fitted to all of it (`fitFor` frames
`res.bounds`, the whole download) — the "heavily zoomed out" view. With the
rule it downloads **4 km** and opens at that scale. The same carry-over is in
*Recompute* of a walkable study (`_paramsFromMeta` again) and in *Move pin*
(`move_pin.dart`, `meta['study_m']`).

**Do — one rule for walkable pin studies, wherever settings are carried:**
a walkable pin study's area is its largest radius after the 2 km cap —
`studyM = min(the carried study_m, max(capped radii))`. Apply it in
`runAsVariant` (to walkable), in *Recompute* of a walkable pin study, and in
*Move pin* of a walkable study. Unchanged: vehicular studies (all paths),
*Run as vehicular* from a walkable study (it keeps what it has), region
studies (their area is the box), *Add radii* (same network, by definition).
- The confirmation the analyst sees before *Run as walkable* (and a walkable
  *Recompute* whose area shrinks) says so in a line, next to what
  `walkableCapDrops` already lists: *"Walkable study: 2 km around the same pin
  (the vehicular study covers 10 km)."*
- Existing walkable studies with a larger area (build 40's, `study_m` 5,000)
  are not touched until the analyst recomputes one; then the rule applies and
  the line says so.
- **Found while checking — Move pin skips the walkable cap itself.**
  `planMovedStudy` (`move_pin.dart`) carries `meta['radii']` as they are, with
  no reference to `walkableMaxRadiusM`: moving one of build 40's walkable
  studies (radii to R5000) would run walkable at R5000, against the owner's
  P26 ruling (walkable: radii up to 2 km, no Rn). Round 41 checked the pin
  screen and the re-run sheet, not Move pin. Apply the cap there too, and name
  what it drops the way the re-run sheet does (`walkableCapDrops`).

**Tests:** `runAsVariant` to walkable on a vehicular study with `study_m`
10,000 and radii to R5000 → the sibling's `meta.json` has `study_m` 2,000,
radii ≤ 2,000, no Rn, fetch radius 4,000; to vehicular from a walkable study →
`study_m` unchanged; walkable *Recompute* of a `study_m` 5,000 study → 2,000;
*Move pin* of a walkable study with `study_m` 5,000 and radii to R5000 → `study_m` 2,000, radii ≤ 2,000, no Rn, the drops named; vehicular
*Recompute* and *Move pin* → `study_m` unchanged; a region study → unchanged;
the sheet's line present when the area shrinks and absent when it does not.

**Not:** no engine change (`core/` 0 files), no native change, no new screen.
App work only; gate: analyzer clean, app suite three times. Report in
`docs/round42-step0.md`, commit, push `round42`, stop.

## Review — step 0 (architect, 1 Oct, `round42` at `6918ff0`) — ACCEPTED

Gated on the exact commit in a separate checkout: engine 194 tests native +
Intel, analyzer clean, app suite **264 passed / 7 skipped, three runs of
three** (249 before; 15 new). `core/`, native files, `app/assets` and
`pubspec.yaml` 0 files. The rule, read in the code: `walkableStudyArea` =
min(carried area, largest radius after the cap), applied to walkable pin
studies in *Run as walkable* and *Recompute* (a region study keeps its box)
and in *Move pin*, which now also caps walkable radii at 2 km without Rn and
names the drops. Vehicular paths unchanged. Also fixed on the way: after
*Run as walkable* from the Library, the new study's route tools took the
vehicular study's radii. Unseen until a device: how the new line reads on a
phone.
