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

**Owner, 2 Oct — never compete with PlaceWright:** every heavy command — `ss-cli`, `cargo test`/`build`,
`flutter test`, the proof scripts, `build-ios.sh`, `notarize-macos.sh` — runs prefixed with `taskpolicy -b`
(background priority: on this Mac it stays on the 4 efficiency cores and leaves the 10 performance cores free;
child processes inherit it). Slower, by design. Measured: a Paris Rn run fell from about 11 cores to about 2.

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

## Build 42 — verified by the architect, 1 Oct

`main` `f28b4c5` (merge `ef358c3`, version 1.0.0+42; `core/` unchanged).
**IPA** 28,294,887 bytes, sha256 `64ad8f25…c5fd`: build 42, 9 engine exports,
Apple Distribution with the App Store profile (get-task-allow false), app
code compiled 1 Oct 09:19, samples and cards identical to the reviewed ones,
P32's wording present in the compiled app. **DMG** `SpaceSyntaxApp-42.dmg`
30,290,013 bytes, sha256 `3fe6a143…7075`: build 42, notarized and stapled
(DMG and app), engine `x86_64 arm64` with 9 exports each, entitlements as
build 41, P32's wording present; **launched from the read-only mount for
20 s, announced, quit cleanly, no crash report.** The owner approved the
TestFlight upload and the Mac publication ("yes mac build also"). Noted by
the coder: Xcode's Mac link fails from the space-containing
`/Volumes/LRP 48GB M4Pro Dock/…` path — build from the `~/Dropbox/…`
symlink.

---

**BUILD 42 SHIPPED, 1 Oct — verified from outside by the architect:** TestFlight 42 VALID (uploaded 09:33,
the verified IPA as is); `mac-42` published, the public DMG byte-identical to the verified and launch-checked
file; `mac-latest.json` → build 42 with its sha256; `mac-41`, `mac-40`, `mac-38` and the map cells unchanged.

---

## OWNER, 1 Oct — build 43 carries two items: the motorway switch and P30

*"ok lets proceed w motorway switch - but verbiage should be: leave out
motorways, expressways, tollways"*; *"ok with p30"*; *"lets do both and
include under Build 43"*.

## Step 1 — *Leave out motorways, expressways, tollways* (P33)

**Why** (round 41, note 5): on the owner's Châtelet study, NAIN at Rn peaks
4–6 km out; the top 1% of streets by NAIN Rn are 70% motorway, trunk and
their slip roads (the Périphérique, A86, A3, the northern and eastern
autoroutes) against under 1% of the network. A ring joined to every radial is
the shallowest thing in the system. The switch shows the city without them.

**Do:** a vehicular-only option, **off by default**, beside *Include private
roads*, worded exactly **"Leave out motorways, expressways, tollways"**. In
the engine's vehicular selection (`osm.rs` `classify`), when it is on, a way
is left out if `highway` is `motorway` or `motorway_link`, or it is tagged
`motorroad=yes`, `expressway=yes` or `toll=yes`. **Plain `trunk` stays** —
EDSA, Aoyama-dori and Singapore's trunk roads are city streets (the walkable
brief's fix 2 found the same). The engine's tag model (`model.rs`) may need
`toll` and `expressway` fields; the app's Overpass query and the region cells
already carry every tag (`out body`; the Manila cells hold 644 keys).
Carried like *Include private roads*: the pin screen, the re-run sheet,
`meta.json` (`exclude_motorways`), the sync recipe, the Library card, the
atlas footer and `REPRODUCE.txt`; `ss-cli` gains `--no-motorways`. Hidden for
walkable studies (they already leave motorways out).

**Report, measured on the owner's data:** what the switch removes on Metro
Manila (the published cells) and on the Châtelet map — by class and by name,
so the owner can see which roads went (expected: Skyway, NLEX, SLEX, CAVITEX,
NAIAX out; EDSA, C-5 in) — and the Châtelet NAIN Rn top 1% before and after.

**Proof:** with the switch **off**, vehicular output byte-identical to
`main`'s `ss-cli` (Singapore, Barcelona with relations, sorted cleaning logs
— `tools/architect/vehicular_proof.sh`, `REF=` a fresh `main` build);
walkable unchanged. Tests: each tag rule; plain trunk kept; off = identical.

## Step 2 — faster cleaning on whole regions (P30)

**Measured in round 41:** the Paris region, walkable, 219,101 segments, takes
**about 12 minutes** on the Mac mini, nearly all of it single-threaded
cleaning (`heal_endpoints`, `rebuild_adj`) before an analysis of about a
minute; `main` takes the same on the same map.

**Do:** profile that run, find where the time goes, and make cleaning faster
**without changing a single output byte** — the cleaned network is an input to
every number. Report the time per cleaning stage before and after, on the
Paris region walkable and on a vehicular region; aim for under 2 minutes on
Paris and report the result against that aim, met or not.

**Proof, against a fresh `main` build of `ss-cli`:** byte-identical results,
GeoJSON, DXF, manifest and sorted cleaning logs on vehicular Singapore and
Barcelona-with-relations (`vehicular_proof.sh`), walkable Venice and
Barcelona, and the Paris region walkable itself; each run twice for
determinism. `analyze.rs` untouched.

**Then:** the build-43 change summary for the owner's approval. P27 (the
natural boundary) stays in this brief's queue after build 43.

## Review — step 1 (architect, 2 Oct, `round42` at `11cd5f5`) — ACCEPTED

The rule, read in the engine: with the switch on, a vehicular study leaves out
`motorway`/`motorway_link`, a `trunk`/`trunk_link` closed to both walkers and
cyclists (`foot=no` and `bicycle=no` — the owner's ruling of 1 Oct, after the
plain `foot=no` version took 15.2 km of EDSA), and anything tagged
`motorroad`, `expressway` or `toll`; walkable studies untouched; `analyze.rs`
0 lines. Gated here at background priority: engine 85 + 13 native and Intel
(one ss-ffi test, `a_finished_analysis_survives_until_its_results_are_written`,
failed once on the Intel slice inside the full run under load and passes
alone — to be made robust in step 2), app suite **285 passed / 7 skipped**
with time limits lifted (a Tokyo legend test had hit its 5-minute limit on the
efficiency cores). The coder's byte-identity proof with the switch off (four
studies, sorted logs) stands.

**The before-and-after, computed here from the coder's two runs** (Châtelet
region map, vehicular, private roads in, 10 km study, NAIN Rn, in-study top
1%): switch off — 59% of the top 1% are motorway/trunk classes (54% by the
rule) against 1% of the network, the Périphérique alone 160 of 720; switch on
— **0%**, the top 1% led by Boulevard Ney and the other Boulevards des
Maréchaux, the Seine quays and Clichy. Mean NAIN Rn of the top 1% 1.97 → 1.15.
With the motorways out, Rn's highest streets are the next ring in, not the
historic core: how Rn reads a ring-and-radial city over 10 km.

## Review — step 2 (architect, 2 Oct, `round42` at `01b3557`) — ACCEPTED

**Proved here, independently, at background priority, against an UNTOUCHED
`main` build** (the coder's Paris reference carried a timing patch):

| run | branch | `main` | outputs |
|---|---|---|---|
| Paris region walkable, 30 cells, R400–R2000 | **245.8 s** | **2,856.0 s** | identical* |
| Barcelona walkable (136 relation squares) | 10.1 s | 28.0 s | identical* |
| Venice walkable | 6.6 s | 22.7 s | identical* |
| Singapore, Barcelona vehicular (`vehicular_proof.sh`) | — | — | identical, sorted logs equal |

\* every file byte-identical except `cleaning_marks.json`, whose marks are
the **same set** (Paris 18,597 = 18,597; Barcelona 1,778; Venice 700) in a
different order — and **`main` itself writes them in a different order on
every run** (three `main` runs of Venice, three orders; HashMap iteration).
Pre-existing, harmless (the order is not drawn), and the reason no
determinism check ever covered that file. The coder's report said "every
output file identical"; strictly that file differs in order — a reporting
gap, not a defect. *Suggested, not required:* sort the marks on output so the
file is deterministic.

Engine tests 86 + 13, native and Intel, all pass — including
`a_finished_analysis_survives_until_its_results_are_written`, whose race
(another test clearing the shared session without the lock) the coder found
and closed. The method, read in the code: each spatial index returns
candidates in ascending order and the original exact test is applied to
them, so the same items are chosen in the same order. `analyze.rs` 0 lines;
no app change. The time was never in `heal_endpoints`: it was four
all-against-all loops in the walkable squares code and a full adjacency
rebuild after every weld in `induce_junctions`.

## OWNER'S APPROVAL, 2 Oct — build 43, and the Mac publication

*"Approve and publish"* — on `docs/build-43-change-summary.md` (round42
`8f96d08`) **with the architect's one correction**: the whole-region dialog's
note that cleaning takes "about 11 minutes on a Mac" is now wrong by an order
of magnitude (P30) and is updated in the same build. Covered: that fix, merge
`round42` into `main`, 1.0.0+42 → 1.0.0+43, the engine rebuilt, iOS and Mac
builds (background priority, from the `~/Dropbox/…` path), the architect's
check of the exact files and announced Mac launch, the TestFlight upload, and
**publishing `mac-43` with `mac-latest.json` → 43**. P27 stays queued.

## Build 43 — verified by the architect, 2 Oct

`main` `863a003` (merge `2e20c5d`, version 1.0.0+43; `analyze.rs` 0 lines
against build 42). **IPA** 28,308,308 bytes, sha256 `b7229b9e…f89d`: build 43,
9 engine exports, Apple Distribution with the App Store profile
(get-task-allow false), app code compiled 2 Oct 15:52, samples and cards
identical, the switch's wording present and the old "11 minutes" note gone.
**DMG** `SpaceSyntaxApp-43.dmg` 30,317,255 bytes, sha256 `ca09fdc0…4e30`:
build 43, notarized and stapled (DMG and app), engine `x86_64 arm64` with 9
exports each, the wording present; **launched from the read-only mount for
20 s, announced, quit cleanly, no crash report.** Approved: upload and
publish.

**BUILD 43 SHIPPED, 2 Oct — verified from outside by the architect:**
TestFlight 43 VALID (uploaded 16:24, the verified IPA as is); `mac-43`
published, the public DMG byte-identical to the verified and launch-checked
file; `mac-latest.json` → build 43 with its sha256 and note; `mac-42`,
`mac-41` and older releases unchanged. Round 42's queue now holds P27 (the
natural boundary) and the owner's open items.
