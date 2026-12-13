## CURRENT STATE — 13 Dec 2026 (read this first; everything below is history)

**Live: Build 52 (`1.1.0+52`), `main` @ `a745ae6`.** Dart-only build on top of Build 51 (engine untouched, results identical to 51). Adds: OpenStreetMap place search where Apple Maps is absent (`app/lib/osm_search.dart`: Photon as you type after 450 ms; Nominatim only on Enter, max 1/s, per its usage policy; never alongside Apple Maps), and the `coverage.json` pre-check in `app/lib/extracts.dart` (methods spec R2.3): pins outside the 14 pre-built PH regions go straight to Overpass with zero GitHub requests, and a study straddling a coverage edge now gets its whole network from Overpass instead of a silently partial one. Gates: `flutter analyze` 0, `flutter test` 420 passed / 7 skipped / 0 failed (394 at 51 + 26 new), 9/9 `ss_*` symbols in every binary.

| Platform | Build 52 status |
|---|---|
| macOS | `mac-52` DMG + `mac-latest.json` on `ss-extracts`; notarized + stapled (sha256 `2c3f7c7f…774e`, 31,127,389 B); launched and stayed up |
| iOS / iPadOS | TestFlight VALID (`tools/asc-status.py 52`), delivery `c7dde16d-08b3-44a7-aaaa-6e8b9258cc83` |
| Android | AAB (sha256 `ed5c637c…c91e`) via `build-android.sh bundle` (Shorebird still needs `shorebird login`); Play internal testing live 13 Dec 12:42; closed test (Alpha) + Data safety update ("In-app search history": collected, not shared, ephemeral, optional, app functionality) submitted for review. Owner drags the AAB in (Play web upload limit) |
| Linux x64 | CI built `linux-52` on `leandrop0x/space-syntax-app`; **mirrored by hand** to `ss-extracts` `linux-52` + `linux-latest.json` (sha256 `98ae6623…c906`) because the repo has no `SS_EXTRACTS_TOKEN` secret — same as build 51 |
| Windows x64 | CI engine parity only; the 4 uncommitted installer files belong to another session; do not touch |

**Published 13 Dec (owner's yes):** `coverage.json` on the `extracts` release (1,027 cells, 14 regions, sha256 `c07c606a…0426`; regenerate with `ss-extracts/make_coverage.py`, or `build_cells.py` writes it); privacy policy on `ss-extracts` main (OpenStreetMap search; Linux covered). Note: the weekly `build-extracts.yml` uploads `cells/*` to `extracts`, which now includes a fresh `coverage.json` for the same regions.

**Old builds archived** (13 Dec, owner's request) outside Dropbox: `/Volumes/LRP 48GB M4Pro Dock/SpaceSyntaxApp-build-archive/` (AAB 49–50, DMG 47–51). Only build 52 artefacts remain in Dropbox.

**Next:** L2 → Build 53: bundled open-licence UI + mono fonts (same widths on every OS, full Unicode in the atlas) + clean `pubspec.yaml` description (**no studio branding**: the app stays an independent open-source community tool). L3–L4 → Builds 54–55: Drive sync on all 5 OSes, tombstones, optional bundle backup. Plan: `SpaceSyntaxApp Docs/SpaceSyntaxApp - Audit Roadmap & Execution Ledger (Post-Build 51).pdf`; overview: `SpaceSyntaxApp Docs/SpaceSyntaxApp - Technical Introduction & Architecture (A3, Build 52 candidate).pdf`. **Never change the store ID `dev.leandrop0x.foreground`.**

---

> **NOTE FOR THE NEXT BUILDER (6 Dec 2026):** the owner ruled that build 50's curve splitting becomes a study setting, off by default — implemented in Build 51 (`1.1.0+51`); see `docs/next-builder-curve-splitting-setting.md` and `docs/review-build50-depthmapx.md`.
>
> **WORKSPACE MOVED, 20 November 2026.** The workspace is now `Dropbox/SoftwareDevelopment/Space Syntax App` on the dock (this repo, `ss-extracts`, `ss-wiki`, `SpaceSyntaxApp Docs`, `SpaceSyntaxApp Play`, same layout). **Work from the no-space shortcut `~/SpaceSyntaxApp/space-syntax-app-v2`**; `~/Dropbox/LRP48GBMiniWorking` is retired and every older path below means the new one. External worktrees (`~/dev/ssa-r45-audit`, `ssa-round46`, `ssa-walkable`) were repaired to this repo. Claude sessions opened at the new folder record transcripts under `~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App` (the watch tools' default `PROJ_DIR`). Verified rollback copy (outside Dropbox): `Working Projects/SpaceSyntaxApp-migration-rollback-2026-11-20` — deleting it needs the owner's yes. First build after the move: watch for space-in-path failures.
>
# HANDOFF — SpaceSyntaxApp session continuity document

**Written 2026-08-21; current state section added 2026-08-23.**
Read this + the memory files first. This document is the deep context; treat it
as authoritative over guesses. Owner: Leandro Poco (leandro.poco@gmail.com),
urbanist in Ayala Alabang, Muntinlupa, PH — space syntax expert, not a systems
programmer; prefers plain-language explanations of technical matters; engaged,
tests on real devices quickly, sends screenshots.


---

## 0a. CURRENT STATE — end of 2026-08-23 (read this first)

> **Jump to 2026-09-21 below for build 40** — the walkable network and the
> Mac update notice, both on TestFlight now. This box is left as it was;
> see the dated entry, not this line, for what is actually current.

### 2026-09-21 — BUILD 40 shipped: walkable network + Mac update notice, TestFlight VALID, Mac DMG built and NOT YET published

Merged `walkable` into `main` (`a40fdac`); `analyze.rs` is 0 lines against
the build-38 commit itself, not just pre-merge `main` — the analysis code
shipping in 40 is the code already on TestFlight. Added the Mac
update-notice the same day, owner-requested mid-ship ("i want the mac app
to update automatically"): a fixed manifest the app checks once a day,
macOS only, silent on any failure, no Sparkle, no new package. Independent
review found two gaps before signing — the Download URL was unvalidated
remote data reaching `Process.run('open', ...)` directly, and the
manifest's own `sha256` was parsed but never shown — both fixed. See
`docs/mac-auto-update-2026-09-21.md` and `docs/build-40-change-summary.md`
for the full account.

Ship gate, every rebuild (four, over the course of this ship — merge, +P22,
+its two fixes, +notarizing): engine 94 native + 94 Intel; `flutter
analyze` clean; `flutter test` 130 passed / 7 pre-existing skips, three
runs, no flakes; Mac universal dylib (`x86_64 arm64`), 9/9 symbols per
slice and in the iOS archive.

**iOS: build 40 uploaded and VALID on TestFlight.** Confirmed with
`tools/asc-status.py 40`. One wrinkle worth recording: Apple's own
`uploadedDate` came back as `2026-09-20T17:32:43-07:00` (Pacific time, with
an explicit offset) but `asc-status.py` truncates the string for display
and silently drops the offset, printing it as if it were a bare timestamp —
made a fresh upload look 7 hours older than it was until checked against
the raw API response. Converted properly, it lines up with the actual
upload to within a minute. The tool's display is worth a small fix; not
done this round, flagged here instead.

**Mac: signed, notarized, stapled, DMG built, independently verified.**
`app/build/macos/SpaceSyntaxApp-40.dmg`, sha256
`79080a6118535d3186d0cae7a680a95c7570626f725439707ead83e0ff84e576`,
25,614,949 bytes. `lipo -archs`: `x86_64 arm64`. `spctl -a -t open
--context context:primary-signature -vv`: accepted, Notarized Developer
ID. `xcrun stapler validate` passes on both the DMG and the app inside.
Launched the stapled app and read the amfid log fresh (`log show
--predicate 'process == "amfid"' --last 5m`): 80 lines, 0 containing
413/denied/reject/fail/error, process stayed up — the check `codesign`,
`notarytool` and `spctl` cannot do on their own (see §3 lesson on `-413`).

**Publishing the DMG and the manifest were held for a separate, explicit
confirmation** — both were named repeatedly, from the very start of this
ship, as the owner's own decision distinct from shipping build 40, and one
round's instructions listed the publish step without re-confirming that
specific point. The owner then confirmed it explicitly, independently
re-quoting the DMG's own sha256 and size back rather than just saying go.
**Published**, same day: DMG at
https://github.com/leandrop0x/ss-extracts/releases/tag/mac-40 (live
asset's digest and size checked with `gh release view mac-40 --json
assets` against the numbers above — match, not asserted); manifest at
https://github.com/leandrop0x/ss-extracts/releases/tag/mac-latest,
`mac-latest.json` built from that same verified digest and fetched back
from the real URL end-to-end to confirm it. The
`extracts-b5`/`-b10`/`-b15`/`extracts`/`extracts-overture` tags were
checked untouched before and after. One slip caught: creating the
`mac-latest` release took over GitHub's "Latest" badge from `mac-40` on
the releases page (cosmetic — the app reads fixed tags, not that flag) —
reset with `gh release edit mac-40 --latest`. The device click-through was
skipped this round — the owner's own explicit call, not an oversight.

**Build 25 is VALID on TestFlight** (uploaded 2026-08-23, ship gate 9/9, owner
approved the change summary). Invite: https://testflight.apple.com/join/PHDjM1YS

Build 25 is the radius fix: the first build whose finite-radius numbers mean what
depthmapX's mean. **Builds 24 and earlier are wrong at R400–R5000** — any study
already on a device was computed the old way and needs re-running. Rn is
unaffected.

Eleven builds shipped on 22–23 August (14–24). Builds 12 and 13 never reached
TestFlight — 12 was blocked on a locked machine, 13 was rejected for a stale
version number.

### 2026-09-18 (later still) — BUILD 3 cut, click-through done, Developer ID signing FIXED (root cause: the profile, not the entitlements)

Architect-Auditor reviewed and approved the §2 engine diff (fingerprints
only, traversal untouched) before this. Ship gate: engine 42 tests green,
`flutter analyze` clean, `flutter test` 58→64 pass / 7 skip (fixture gaps,
unchanged), `flutter build ios --no-codesign` compiles the §8 Swift for
real (not just typechecked). `results_bin_roundtrip_test.dart` added per
the Architect's request: a results.bin read by Dart and written back
unchanged is byte-identical to the engine's own file, first try — nothing
to document as a difference because there is none.

**Developer ID + notarization is not enough to launch on this Mac.**
`tools/build-macos.sh`'s recipe (Developer ID sign + embedded
`SpaceSyntaxApp Developer ID` profile) built and gated clean, and
notarized successfully (`xcrun notarytool submit ... --wait` → Accepted,
stapled, `spctl` accepts it) — but the app still would not launch:
`RBSRequestErrorDomain Code=5 "Launchd job spawn failed"`, no crash report
at all (nothing runs long enough to crash). Re-signing with the
entitlement corrected to match the profile exactly (wildcard
`ubiquity-kvstore-identifier` instead of the specific one) did not fix it
either, re-notarized and cleanly re-tested. The SSapp Architect-Auditor
session ad-hoc signed the build in the meantime (plain `codesign --sign -`,
the four `com.apple.security.*` entitlements only, no team/App-ID/iCloud
entitlements at all) and that launches fine — matching how build 2 also
ran (HANDOFF's earlier note: "ad-hoc signed, owner approved") — and did
the click-through below on that stopgap while the Architect diagnosed the
real cause in parallel.

**Root cause, found by the Architect: `amfid -413 "No matching profile
found"`.** `tools/build-macos.sh` signs with THIS Mac's own Developer ID
certificate (legacy type, SHA-1 `99E98A81…`, serial `69A94E2B2CA8327C` —
see `ref-signing-identities` memory) but
`app/macos/Runner/SpaceSyntaxApp_DeveloperID.provisionprofile` listed only
the Air's G2 certificate (serial `54C2C87DE6AF512BA09C344CD003CD00`).
Every check that ran before this one — `codesign --verify`, notarization,
`spctl` — passed, because none of them check the signing certificate
against the embedded profile's own list; only AMFI does, and only at
process launch, which is why it looked like a deeper, unexplained failure
for two full re-notarization cycles. **Fixed**: `tools/asc-api.py` gained
`make-profile-macos NAME PATH`, which regenerates the MAC_APP_DIRECT
profile with EVERY `DEVELOPER_ID_APPLICATION*` certificate on the account
(all three — this Mac's, the Air's G2, and the one whose key memory says
is lost, which costs nothing to include and saves doing this again if that
machine is ever found) rather than whichever one happened to be current
when the profile was last made, and saves the raw profile straight into
the repo path (a MAC_APP_DIRECT profile is not device-scoped, so there is
nowhere else it needs to go). Ran it; the new profile carries all three
SHA-1s, `99E98A81…` among them. `tools/build-macos.sh` now has a ship-gate
step for exactly this: before signing, it reads the local keychain's
Developer ID SHA-1 and the embedded profile's `DeveloperCertificates`,
and refuses to proceed if the former is not in the latter — so if this
ever drifts again (a fourth machine, a revoked cert) the build fails
loudly with the regenerate command printed, instead of shipping something
that only fails at the analyst's own launch. **Verified for real, not
just gated**: rebuilt, `codesign --verify --strict --deep` passed,
installed over the ad-hoc build, launched — stayed up, `log show` against
`amfid` in that window shows nothing, Studies screen rendered. **iCloud
sync also came alive for the first time on this Mac** (a side effect of
now HOLDING a real, profile-backed identity+entitlement rather than a
guess): the Library went from 2 studies to 16, pulling in pins from the
owner's other devices — a good sign, not a bug, and nothing was clicked
into once real data appeared.

**Click-through, on the ad-hoc build, against the owner's real London and
Manila studies**: Studies list renders both correctly; opening London
shows the P11/P12 window title, radius chips, measures; the new Re-run…
sheet opens with all four choices worded as designed; Remove radii lists
every current radius; Move pin's coordinate dialog and "choice depends on
every street" summary dialog both work, correctly reporting "nothing to
carry over" for this zero-gate study. **Two real defects found and fixed
on the spot:**
1. **Add radii offered R10000 for a 5 km study that cannot support it.**
   `radiusFitsExistingMap` existed in rerun.dart as a safety check inside
   `addRadii` but the results screen's candidate list never called it —
   the sheet would have offered a radius, spent real compute, and only
   then refused at the fingerprint check. Fixed by extracting
   `radiusFitsMap` (same logic, no meta.json read needed) and calling it
   from the candidate filter; `rerun_test.dart` added to pin the check
   itself. Confirmed on the rebuilt app: "Nothing available" now, correctly.
2. **The Library's long-press menu never got a Re-run… entry at all** —
   only the results screen did. Both were meant to have it (§2, the ux-round
   doc, and this file's own build-3 write-up said so before this was caught).
   Added `_rerunMenu` to studies_screen.dart, reusing `handleRerun` and the
   existing `_movePin`.

**A real near-miss during testing, worth recording so it is not repeated:**
raw synthetic mouse clicks (System Events' AX-based `click` does not
register on this app at all — Flutter's macOS accessibility tree is one
opaque `AXGroup` with no per-widget semantics, so real `CGEventPost`
clicks were used instead) landed on a moving target when the app's window
changed size/position between screenshots, and one stray click reached
"Run" on a just-opened Paris pin screen — a real 96k-street, ~79-minute
study started computing on the owner's device before it was caught.
Stopped cleanly at 22% via the app's own Stop button (checkpointed, no
data lost — same mechanism as any other interruption), then the whole
study folder was deleted from disk once the app was fully quit. Nothing
of the owner's was touched; both real studies (London, Manila) are
untouched. Lesson for next time: re-verify window position immediately
before every click, not just at the start of a sequence — a screenshot
even a few seconds old is not a bound on where the window still is.

**Not done from build 3**: TestFlight (phone engine libraries need
rebuilding first, and that needs its own approval — next). §8 remains
unmeasured on a real device. The Developer ID signing/profile problem
above is now fixed and verified, and the properly-signed build (with
working iCloud sync) is what is actually installed as of this entry.

### 2026-09-18 (evening) — RESUME, NAMES, NAVIGATION (read before touching the pipeline or a checkpoint)

Build-1 work of `docs/ux-round-2026-09-18.md` (§9 + C1, §5, §1), in the tree;
punchlist P9, P11, P12, P17-P19 and C1 say what and why. How to think about it:

- **A run is a `StudyRun` (lib/pipeline.dart), not a screen.** It owns the
  engine session — ONE per process — and outlives `PipelineScreen`
  (lib/screens/pipeline_screen.dart), which is only a view (`attach`/`detach`).
  A busy run keeps going when its screen closes; an idle unwatched one frees
  the engine. Anything else that loads a network (`prepareRouting`,
  `runFullPipeline`) calls `StudyRun.releaseIdle()` first, which refuses while
  a run is busy. Never call `engine.stageFree()` from a screen again.
- **Checkpoint "SSC3"** (ss-ffi `CKPT_MAGIC`) stores origins-done PER RADIUS
  plus identity (radii values, graph fingerprint, origin-set fingerprint,
  sampling). `next_pass` regroups from any state, so the planner may pick any
  grouping on resume. A mismatch returns `checkpoint_rejected` + reason and
  touches nothing; the app asks. `checkpoint_now:true` saves without
  computing (Stop, and §8's expiry). A final checkpoint is written at the
  finish line; the APP deletes it after normalisation. The header layout is
  pinned by `app/test/fixtures/ckpt_v3.bin`, read by both sides' tests —
  change the layout, update `lib/study_store.dart`, regenerate with
  `SS_WRITE_FIXTURES=1 cargo test -p ss-ffi checkpoint_v3_layout`.
- **Chunk responses changed meaning**: `done`/`total` are radius-origin units;
  `pass_from`/`pass_to`/`pass_done`/`pass_total`, `segments`,
  `radii_complete` are new. Size chunks from `pass_total`.
- **meta.json is manifest-first**: written at stage 0 with `status: running`,
  `started`, `plan`, `gate_list`; `analysis_started` at stage 3;
  `last_error` on failure; `status: complete` at the end. ALWAYS merge through
  `updateStudyMeta` — never rewrite meta.json whole (frames, §3, will live there).
- **An unfinished study keeps its own `extract.json`**; on completion it moves
  back to the shared cache. Analysis chains into normalisation by itself.
- **SSC2 checkpoints are listed but not continued** — including the London
  R10k run the owner started at 15:03 in the c165e65 app, if it is interrupted.
- **Tests**: widget tests set `containerRoot` once in `setUpAll` and mock the
  window, menu, cloud, device and wakelock channels (navigation_test.dart is
  the template). Flutter tests run as Android, so the Mac menu keys on
  `defaultTargetPlatform`, not `Platform.isMacOS`.
- **GUI testing while the owner's app runs**: never launch a second copy of
  the real bundle — it shares his container. Copy the .app, set
  CFBundleIdentifier to `dev.leandrop0x.foreground.uitest`, re-sign ad hoc
  with the extracted entitlements: its own empty container.
- **Found on the way**: results.bin was never used (written before its
  payload; P17, fixed); a bundle could carry another study's tables (P18,
  guarded); a region was used only when it held the WHOLE map — **fixed the
  same day, see the P19 entry below.**
- **Frames and pictures (§3, §4, build 2)**: a frame is centre + GROUND
  extent (`lib/frames.dart`), stored under `frames` in meta.json. Pictures
  (`lib/sheet.dart`) use the atlas page geometry in PDF points and the
  atlas's shared wording functions (`atlasMapTitle`, `atlasLegendRows`, …
  in atlas_pdf.dart) — change a word or a break in one place and both
  follow; `sheet_test` fails if they drift. Draw anything metric in GROUND
  metres: display metres are Mercator (x 1/cos lat) — the atlas scale bar
  got that wrong until P20.

### 2026-09-18 (later) — P19: a region covering only PART of a map is no longer ignored

`acquireExtract` (`app/lib/acquire.dart`) used to ask `regionFor` for a single
region that fully **covered** the fetch box; a region overlapping only part of
it (London: a 24×22 km region under a 40 km map) failed that check and the
whole map was re-fetched from Overpass every time — the region's cells sat on
disk unused. Now `regionCellsForBox` (`app/lib/regions.dart`) reads every
0.05° cell the box needs from ANY downloaded region that already has it —
cells from more than one overlapping region combine — and returns the
`[la, lo]` indices still needed. `fetchMissingCells` fetches only those, one
0.05° tile at a time via `fetchTileRaw` (the same call a region download
uses), and saves each fetched cell into whichever region's extent contains
it, so the gap closes permanently rather than being re-fetched next time too.
**A missing cell file counts as a confirmed-empty water cell — skip it, do
not fetch it — only when a COMPLETE region's extent contains it**; an
interrupted region proves nothing about a cell it never reached, so that
cell still goes to `missing`. `acquireExtract` falls through to the old
static-extract/full-Overpass path only when no region has anything for the
box at all (`RegionCells.used == 0`) — outside every region, nothing changed.
The pin-screen status line (`_regionStatus` in `pin_screen.dart`) now reports
real cell counts via the cheap `regionCellCoverage` (existence checks only,
no decoding — it redraws on every crosshair move) instead of the old
"the whole map comes from the network", which was no longer true. Tests:
`region_cells_test.dart`, 6 cases — the load-bearing one fetches the same
four cells two ways (two from a region's disk cells, two from a fake
`TileFetcher`) and asserts the assembled nodes and ways are identical to
fetching all four fresh, by construction (both paths run the same
deterministic cell-content generator, so "read from a region" and "fetch it"
are checked to mean the same thing, not just to both return *something*).
`flutter analyze` clean; full `flutter test` 41 pass / 7 skip (fixtures
still absent — unchanged from before this entry).

### 2026-09-18 (night) — §2: add radii exactly, move the pin, and the dead `_rerun` is gone

The re-run sheet from `docs/ux-round-2026-09-18.md` §2, in the tree; punchlist
P15 says what and why. Traversal untouched (analyze.rs, unedited); no new FFI
symbol; ship gate unchanged.

- **The engine now hands back its own identity.** `graph_fingerprint`/
  `origins_fingerprint` already existed (SSC3's own resume guard) but were
  never exposed past the checkpoint file. They now ride along as
  `"graph_fp"`/`"origins_fp"` hex strings in `stage_analyze_chunk`'s
  response, `stage_normalize`'s header (so engine_out.json carries them),
  and `write_results_bin`'s trailer (so results.bin does too) — added to
  five call sites in ss-ffi, all additive JSON fields, nothing else changed.
  `saveStudy` (pipeline.dart) now records them into every study's
  `meta.json` at completion.
- **Add radii, exact.** `lib/rerun.dart:addRadii` runs a FRESH session for
  ONLY the requested radii (never Rn again — the study already has it, and
  Rn is 71–91% of the bill at scale), checks its `graph_fp`/`origins_fp`
  against the study's own, and — only on a match — unions the two
  already-finalised results into the study (`lib/radii_merge.dart`,
  `lib/results_bin_io.dart`): every OLD value is copied byte for byte off
  disk, never recomputed, so there is no rounding-composition risk (results
  round CH/TD but NACH/NAIN are derived from the unrounded sums at write
  time — copying the ALREADY-WRITTEN values sidesteps that pitfall
  entirely rather than working around it). A radius bigger than the
  study's own largest is refused before anything computes — it needs a
  bigger map (2×Rmax fetch rule), which changes every choice value, so
  that is Move pin's job, not Add radii's (`radiusFitsExistingMap`).
  `writeMergedStudy` rewrites BOTH results.bin and engine_out.json, because
  `buildStudySidecars` (the atlas/thumbnail rebuild) reads engine_out.json
  only, never results.bin — leaving it stale would have made the atlas
  silently ignore whatever was just added.
- **Remove radii**: `lib/rerun.dart:removeRadiiFromStudy` drops columns via
  the same writer. No engine call.
- **Move pin is a full re-run** (`lib/move_pin.dart`): a new studyId at the
  new pin, `derived_from` linking it to the old one, name/radii/study_m/
  private-roads carried verbatim, edits carried only where BOTH their
  endpoints still fall inside the new map's fetch circle (a plain distance
  test — `_withinNewMap`), the rest counted and dropped, never silently.
  Gates are NOT written per-study here: they are one app-wide list
  (`gates.json`) already applied to whatever a study's map reaches, so
  "carrying" them would be fabricating a `meta['gate_list']` before any run
  — the plan only COUNTS how many still fall inside, for the one-sentence
  summary, and `meta['gate_list']` fills in normally once the moved study
  actually runs. The new study is written with `from_cloud: true` (no
  results yet) so the Library shows "tap to run" — the same field an
  arrived-from-another-device pin already uses (`study_store.dart`'s
  `readStudy`); there is no separate "pending" status to invent.
- **`_rerun` in results_screen.dart is gone** — it was never wired to
  anything (confirmed by the analyzer's `unused_element` and a grep for
  every call site). Replaced by a real "Re-run…" bottom sheet
  (`ResultsScreen.onReRun`/`onMovePin`, a `RerunRequest` sealed class) on
  both the results screen and the Library's long-press menu, both driving
  the same `lib/rerun.dart:handleRerun` dispatcher — one implementation
  instead of the two near-duplicate `runFullPipeline` call sites that used
  to live in `pipeline_screen.dart` and `studies_screen.dart`.
- **Tests, in order of what they prove**: `add_radii_from_independent_
  sessions_matches_one_shot` (ss-ffi) proves the numerical guarantee
  add-radii depends on — two fresh, INDEPENDENT session opens (not a
  resume) of disjoint radii sets union to bit-for-bit what one session
  computing them together would store — modelled on
  `resume_under_any_grouping_matches_single_pass`; mutation-tested (asking
  the "added" session for the wrong radius fails it with a clear diff,
  confirmed then reverted). `results_bin_io_test.dart` (5) and
  `radii_merge_test.dart` (7) prove the Dart read/write/union/drop logic
  structurally, including NaN (an unrun origin under sampling) surviving
  the round trip and serialising as JSON `null`, never a number. `add_radii
  _test.dart` proves the WHOLE app path end to end against the real engine
  (fixtures-irregular.json) — a study run with radii A, extended with B via
  `addRadii`, matches a one-shot A∪B run field for field; mutation-tested
  (perturbing the merge's added values fails it, confirmed then reverted).
  `move_pin_test.dart` (4) proves the carry/drop geometry and that a moved
  study reads back as `StudyStatus.fromCloud`. `flutter analyze` clean;
  `flutter test` 58 pass / 7 skip (same fixture gaps as before); engine 42
  tests (29 ss-core + 13 ss-ffi).
- **Not done**: Normalisation-only (re-deriving NACH/NAIN from a study's
  raw accumulator without a full re-run) needs the finish-line checkpoint
  kept as a permanent sidecar instead of deleted after normalisation — a
  separate, smaller change, left for whoever picks up the rest of §2's
  sheet. The Re-run sheet does not offer it yet.
- **The London run finished on its own, 16:33–16:58, 5 km study radius,
  radii to 5000 — not 10 km/R10k as earlier assumed.** `status: complete`,
  all sidecars written, nothing interrupted. Not touched at any point this
  session (checked repeatedly with `pgrep`/`lsof`/file reads only).

### 2026-09-18 (night, after §2) — §8: the iOS 26 background-leg plumbing, NOT measured on a device

Punchlist P16. Researched from Apple's actual documentation and forum
threads first (not recall — `BGContinuedProcessingTaskRequest` is iOS 26,
newer than any training data), and the Swift additions were typechecked
against the real iOS 27 SDK on this machine (`xcrun swiftc -typecheck`,
deployment target 15.0) — they compile; a real build was NOT attempted, per
the standing rule not to touch the app while London's run might still be
live (it had in fact finished, see above, but the rule was followed before
that was known).

**Shape of it**: the request is submitted when stage 3 (analysis) STARTS,
not when the app backgrounds — the API requires an explicit foreground user
action, and by the time backgrounding happens it is too late to ask.
`ios/Runner/AppDelegate.swift` registers the task type in
`didFinishLaunchingWithOptions` (before that method returns — an earlier,
stricter requirement than ordinary Flutter plugin setup) and submits the
request from a new `dev.leandrop0x.foreground/bgtask` channel when Dart
calls `start`. The registration closure's job is narrow: hold onto the
granted `BGContinuedProcessingTask`, wire its `expirationHandler` to tell
Dart `"expiring"`, and relay `progress`/`title` updates back onto the
system's own UI. **The actual computation is not started from that
closure** — it is already running as ordinary Dart/Flutter execution
(`StudyRun._runAnalysisChunks`, split out of `_analyse()` so a
`try`/`finally` around it calls `ContinuedProcessing.start`/`stop` exactly
once regardless of which of the three exits — stopped, refused, finished —
the loop takes). Expiry is wired straight to the SAME `requestStop()` the
analyst's own Stop button already uses, which was already checkpointing
every chunk while backgrounded (P9/C1) before any of this — §8 adds no new
save path, only a longer window for the existing one to matter in.
`lib/continued_processing.dart` is a no-op off iOS or below iOS 26
(`Platform.isIOS` check on the Dart side; `#available(iOS 26.0, *)` on the
native side), so the deployment floor stays 15 and nothing about existing
behaviour changes for anyone not on 26.

**Two real bugs found while researching, both still open on iOS 26.2
beta 3 per Apple's own forum**: (1) the task PAUSES when the device is
genuinely locked (not just backgrounded/screen-off) — an assertion
oversight Apple's own DTS engineer confirmed (FB19916760), fix pending.
This means a phone put in a pocket, screen off but unlocked, keeps running;
actually locked, it stalls until unlocked, then presumably resumes — not an
expiry, just wall-clock unpredictability, which the existing checkpoint
discipline already tolerates. (2) registration has been reported to
silently stop firing between OS point releases on at least one device,
resolving itself without a code or config change — cause undetermined,
mentioned so it is not mistaken for this app's bug if it recurs.

**What "done" needs and cannot be produced from a desk**: measured on the
owner's own iPhone and iPad, a ~30k-segment and a ~200k-segment study —
how many legs an interrupted-by-backgrounding run actually gets, minutes
allowed per leg, the memory ceiling observed (the planner reads live
headroom already, C1's own guard applies here unchanged), battery per
hour. The 3-second grace window in `AppDelegate.swift`'s
`expirationHandler` (a bounded wait for Dart's own confirmation before
calling `setTaskCompleted` unconditionally, since the OS deadline is real
and unpublished) is a guess pending that measurement, not a number from
Apple's documentation.

**Not touched**: Info.plist gained `BGTaskSchedulerPermittedIdentifiers`
(`dev.leandrop0x.foreground.analysis`) and `UIBackgroundModes: processing`
— no ship-gate change (no new FFI symbol, this is app-shell only). `flutter
analyze` clean; `flutter test` unaffected (58/7, `_analyse()`'s split
exercised for real by `study_run_test.dart` and `add_radii_test.dart`,
which both still pass end to end through the real engine).

### 2026-09-18 — THE MEMORY STUDY: it was one fold (read before touching analyze.rs)

The Mac app reached 10–19 GB on a 246,398-segment × 11-radius study and got
the 48 GB mini thrashing twice in a day. Measured with the engine driven
exactly as the app drives it (session + 2,000-origin chunks, no Flutter):

| engine, 14 threads | peak | CPU | per chunk |
|---|---|---|---|
| as shipped — one working set per rayon SPLIT | **10.29 GB** | 1254% | 49 s |
| `with_min_len` — one set per thread | 1.99 GB | 724% | 65 s (rejected: tail idles) |
| **pooled working sets (built into the mini's local Mac app; UNCOMMITTED, not on TestFlight)** | **2.54 GB** | 1270% | **46 s** |

The audit's H5 was mis-modelled: rayon calls a fold's identity once per
*split*, not per worker, and under work-stealing a chunk splits 40–60 ways —
each piece zeroing ~180 MB (accumulator + traversal table + a second
accumulator for the reduce identity). `run_indexed` now LEASES working sets
from a pool (`Lease`, Drop returns the set) and reduces with a free `Acc::empty`.
Live sets ≤ running pieces = threads; splitting and stealing unchanged;
unsampled sums are whole bin counts so results are bit-identical; 35 tests pass.

Second half: the macOS budget channel reported a CONSTANT 60% of RAM, so the
planner never saw another process eating the machine and never engaged its
own thread cap or radius batching. It now reports free + inactive +
speculative + purgeable pages (`host_statistics64`), like iOS's headroom.
Proof in the app itself: the 246k × 11 Manila study (pin 14.5908, 120.9762,
10 km) completed 13:06 with a **3.9 GB peak** for the whole app across all
four stages (sampler, 60 s cadence) — the remaining 68% of stage 3 took 36
minutes at a flat 3.0–3.1 GB. Both changes are uncommitted in the working
tree as of this entry; the iOS/TestFlight builds do NOT have them yet.

Also that day: Synology Drive's file provider + UI held ~40 GB of the mini
(macOS respawns the extension after a kill — disable it in Login Items &
Extensions → File Providers for long runs); the mini has NO backups; the Mac
app was built and installed on the mini ad-hoc signed (local only). Developer
ID: the original 20 Aug cert's private key is gone from the mini; Xcode's
"Developer ID Application" mints the LEGACY type (expires 1 Feb 2027 — the old
intermediate's date), a G2 (to 2031) must come from the developer portal; the
ASC API refuses Developer ID creation without Account Holder, so
`asc-make-cert.py developer-id` cannot work. The Air holds the G2.

### 2026-09-18 (night, later) — BUILD 38 on TestFlight (pooled engine + SSC3 reach a phone for the first time), the sidecar race, and a notarized Mac DMG

The Paris study ("Avenue du Général de Gaulle area — Avenue de Friedland ·
Avenue de Wagram", R5000, started 19:29) finished on its own at 19:56,
untouched throughout — nothing above was built or installed until it showed
`status: complete`.

**A real flaky-test root cause, fixed**: `buildStudySidecars` (thumbnail +
atlas rebuild, four call sites — the normalize step in pipeline.dart, and
add/remove/recompute in rerun.dart) fires `unawaited` after every completed
run and nothing ever joined it. Its first read of `engine_out.json` sat
outside any try/catch, so a study folder deleted mid-read (exactly what a
test's `tearDown` does, and exactly what an export or a delete right after a
finish could do in the real app) threw uncaught in the isolate — worse under
load, since the isolate takes longer to spin up, giving the delete more time
to win the race. Fixed: the isolate body is fully guarded (a vanished folder
is now just "no sidecar," same as the cases already handled there), and
`StudyRun.releaseIdle()` — which already runs before anything that starts a
new network operation or hands off the engine — now waits for any sidecar
writes still in flight. `flutter analyze` clean; full suite 10/10 clean under
real load (64/7, unchanged); engine 42/42. Commit 88dd25d.

**BUILD 38 UPLOADED TO TESTFLIGHT, owner-approved.** First phone build
carrying: pooled engine working sets (10.3→2.5 GB peak on the same
computation — this matters far more at the phone's ~3 GB budget than on the
Mac), SSC3 checkpoints (C1 fixed), one-tap resume, names, navigation, frames,
JPEG/PNG export, add-radii/remove-radii/move-pin, P19's partial-region-cover
fix, and the §8 iOS background-leg plumbing (compiled and shipped, still not
measured on a device — see the new protocol doc below). Ship gate: engine
42/42, symbols 9/9 (source vs. Release.xcconfig, and in the shipped binary),
CFBundleVersion 38 everywhere (pubspec/archive/IPA), iCloud entitlement
present (`ubiquity-kvstore-identifier`), `UIBackgroundModes: processing` +
`BGTaskSchedulerPermittedIdentifiers` present. **Android stays on 37** — its
engine library has not been rebuilt with the pooled-engine/SSC3 changes.

**Notarized Mac DMG, built, installed, and PROVEN to launch clean** — not
just gated. `tools/notarize-macos.sh` is new: build-macos.sh's sign+gate,
then notarize the app, staple it, build the DMG, sign/notarize/staple the DMG
itself too (a downloaded DMG carries its own quarantine flag, checked
separately from the app inside it — stapling only the app leaves the disk
image itself flagged until opened once online), verify both with
`stapler validate` + `spctl -a -vv`, print the sha256. Run twice tonight —
once by hand, once as the script — both produced an `accepted` /
`Notarized Developer ID` result at both levels. Installed the DMG's app over
the build-3 install (idle at the time — Paris had already finished),
launched it, and proved it for real: process stayed up, `log show --predicate
'process == "amfid"'` over the install+launch window showed **241 lines, 0**
containing 413/error/denied/reject/fail; `SyncedDefaults` logged
`kvs/register` → `kvs/synchronize` → `kvs/get-change-token` →
`kvs/save-change-token` → `kvs/cloud-sync` cleanly on launch (iCloud KVS sync
alive); all 16 studies present, untouched by the reinstall (the container is
separate from the app bundle). Output:
`app/build/macos/SpaceSyntaxApp-38.dmg`. **Published, owner-approved**:
github.com/leandrop0x/ss-extracts release tag `mac-38`, sha256 in the
release notes.

**Correction, same night: build 38's Mac release was NOT actually
universal**, despite its first release notes claiming "Apple silicon or
Intel." `tools/build-macos.sh` only ever built the engine for this Mac's own
arch (`cargo build --release`, no `--target`); the app executable and the
Flutter framework are universal because Xcode makes those universal without
being asked, so the mismatch was invisible past launch — an Intel Mac would
have opened the app and failed at the first engine call. Owner caught it
(`lipo -archs` on the embedded dylib: `arm64` only). The `mac-38` release
notes were corrected immediately (said arm64-only, plainly) while the real
fix was built. `tools/build-macos.sh` now builds `aarch64-apple-darwin` and
`x86_64-apple-darwin` separately, `lipo -create`s them into one dylib, and
gates on `lipo -archs` showing BOTH before signing — checked on the
intermediate dylib, on each thinned slice's nine symbols separately (a
symbol missing from only one slice would still pass a same-arch `nm` check),
and again on the dylib actually embedded in the signed app. Verified with a
real build on this Mac, notarized, stapled, and **owner-approved to swap
into the same `mac-38` release** (asset replaced, sha256 changed, notes say
so) rather than wait for a separate numbered build — CFBundleVersion stays
38 either way, and leaving a known-broken-on-Intel asset live under an
already-corrected label served nobody. `docs/user-guide.md` gained an
"Installing on a Mac" section (§1a) pointing at the ss-extracts releases page
and saying plainly to check each release's stated architecture support
before installing on Intel.

**A real finding from the Architect-Auditor's own check, not this session's:
the Intel slice is equal in results, not in bits.** The same fixtures run
through `ss-cli` built for arm64 and for x86_64 (under Rosetta) produce
byte-identical results TABLES, but `segments.dxf` coordinates differ in the
16th decimal digit — the two chip families' floating-point maths libraries,
not a bug in this port. **Do not claim bit-identity across chip families**,
and note the consequence for the sync design: `graph_fp`/`origins_fp`
(the fingerprints add-radii, move-pin and checkpoint-resume all compare
against) are computed from floating-point state and so may legitimately
differ between an Apple-silicon Mac and an Intel Mac analysing the exact
same study — a checkpoint or an add-radii request should be expected to
refuse across that boundary, correctly, not treated as a bug if it does. A
single Mac always runs its own native slice consistently (the universal
binary does not switch architectures mid-study), so this only matters for a
study started on one Mac and continued on a different one of the other chip
family — worth a line in the user guide if that scenario ever comes up in
practice; not urgent, not yet done.

**The public `mac-38` file, as it stands right now: 25331875 bytes, sha256
`88a9faa1b64e43d8d8f9b4460886de9f6e5e56f9430df99ceb2ce50a13a0da7a`.** As of
the Architect-Auditor's 23:25 review this exact file had never been
installed or launched by anyone — the launch proof earlier that night
belonged to the FIRST (arm64-only, since deleted) asset. **Fixed the same
night, owner-approved**: downloaded fresh from the release (not the local
build artifact), sha256 verified against the number above BEFORE installing,
installed over the mini's `/Applications` copy, launched. Process stayed up
(29+ s, stable, idle CPU); `log show --predicate 'process == "amfid"'` over
the install+launch window: 79 lines, **0** containing
413/error/denied/reject/fail; `SyncedDefaults` logged the full
`kvs/register → kvs/synchronize → kvs/get-change-token → kvs/save-change-token
→ kvs/cloud-sync` sequence cleanly. This exact published file is now proven,
not just gated.

**Build 39 prep — measured, not assumed, how far arm64/x86_64 divergence
actually reaches into results (owner-approved verification, real city
extract, both `ss-cli` binaries built and run on this Mac).** Real network:
the Paris extract already on this Mac (111,175 segments after cleaning,
16,987 in the R5000 study area), R1200, vehicular. **NC, TD and NAIN are
IDENTICAL on every one of 111,175 segments, both architectures.** CH and
NACH (which derives from CH) differ on 367 segments — **0.33%** — median
relative difference among those a tiny 0.15%, but the tail is real: the
largest is 527 on a base value of ~6,300 (8.4% relative). Despite that,
**Spearman ρ between the two architectures' NACH is 0.9999999999994351** —
for any practical reading of the map the two are the same. The likely
mechanism, consistent with the DXF finding above: CH's tie-break ("a tie
gives one route the whole journey," ported faithfully from salalib) compares
floating-point metric distances: a route that is an EXACT tie on one chip
family's math can be a near-tie (not exact) on the other's, flipping which
segment gets the whole journey's credit — a large, localised swing for the
small number of genuine near-ties, and nothing at all for every other
segment. **This is not a bug in the port** (both architectures are
internally consistent with the same algorithm, faithfully) — it is why the
Architect-Auditor's warning stands exactly as written: never claim
bit-identity across chip families, and `graph_fp`/`origins_fp` (and so
checkpoint resume, add-radii's fingerprint check) should be expected, not
merely tolerated, to disagree for a study analysed on an Intel Mac vs an
Apple-silicon one. Scratch files not kept; the numbers above are the record.

**`docs/background-processing-protocol-2026-09-18.md`** is a one-page,
plain-language protocol for measuring §8 on the owner's own iPhone and iPad
with build 38: two studies (~30k and ~200k segments), background (never
force-quit) and watch the system's own Dynamic Island/Lock Screen progress
indicator plus the Studies list's own state line, repeat once with the
device genuinely locked (Apple's own confirmed bug: a locked device pauses
the task rather than continuing it — FB19916760, referenced above). Honestly
flagged: build 38 keeps no separate log of leg boundaries — what's on screen
*is* the record for this first pass. A finer-grained log (exact leg
start/stop times, expiry reasons) is possible but is its own small addition
and its own TestFlight build; not done, pending the owner seeing these first
results and deciding whether it's worth it.

### 2026-09-18 (night, later still) — the Android toolchain, on the mini for the first time (owner-directed)

From nothing: Temurin JDK 17 at `~/dev/jdk-17` (Adoptium, official OpenJDK
distribution — no Homebrew on this Mac), Android SDK cmdline-tools +
platform-tools + `platforms;android-34` + `build-tools;34.0.0` +
**NDK 28.2.13676358** (the exact version the Air uses) at
`~/Library/Android/sdk`, `cargo-ndk`, and the three Rust Android targets
(`aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android`).
`JAVA_HOME`/`ANDROID_HOME`/`ANDROID_NDK_HOME` + PATH added to `~/.zshrc`,
mirroring the Air's layout exactly. ~5 GB on disk, not the ~10 GB estimated.

**Proved with a real build, not just installed**: `tools/build-android.sh
all` cross-compiled the engine for all three ABIs and Gradle assembled a
real APK (64 MB) — verified INTERNET permission present and
`libss_ffi.so` bundled for arm64-v8a/armeabi-v7a/x86_64, all fresh from this
machine's own compile (the two that already existed in the tree, dated
Aug 29, were stale — evidently synced from the Air via Dropbox, since
`app/android/app/src/main/jniLibs/` sits inside the synced tree and isn't
one of the `com.dropbox.ignored` build directories).

**A real bug found and fixed**: `tools/build-android.sh`'s INTERNET-gate
globbed `build-tools/*/aapt2` unquoted, assuming exactly one build-tools
version would ever exist. The moment Gradle auto-installed 36.0.0 on top of
the 34.0.0 from sdkmanager (ordinary AGP behaviour — expect it again),
the glob expanded to both paths and the second became a bogus argument to
the first, failing with a confusing `unknown subcommand` error that has
nothing to do with what's actually wrong. Fixed: picks the newest version
with `sort -V`, deterministically. Commit 2d21017.

**Both things above, resolved the same night, owner-directed:**
1. `key.properties` now lives at `~/keys/spacesyntaxapp/key.properties` on
   the mini — genuinely outside the repo (and so outside Dropbox and git
   both), beside where the `.jks` already correctly lived. `build.gradle.kts`
   and `tools/make-android-key.sh` both read/write that path now; the old
   `app/android/key.properties` was copied there first. **Correction (caught
   by the Architect-Auditor seat, not by this session): this entry originally
   said the content was "never printed" — false.** Before the copy, this
   session ran `cat key.properties | sed 's/password=.*/password=[redacted]/'`
   to show the owner the file's shape. The real fields are `storePassword=`
   and `keyPassword=` — capital P — so the lowercase pattern matched nothing,
   the redaction silently did nothing, and the real password printed in full
   into this session's own tool output. Not caught at the time. **The old
   upload key must be treated as exposed** — it never signed a Play upload
   (confirmed), rotation was already the plan, and now it is not optional.
   `tools/make-android-key.sh` currently REFUSES to run while the old `.jks`
   exists (no rotate/replace path) — that blocks the rotation and needs
   fixing before it can happen. Lesson recorded for every future secrets
   touch, this session's and any other's: never `cat` a secrets file, filtered
   or not — check by value and count against the real field names, not by
   pattern-matching a guessed one. **NOT deleted, and staying that way for
   now** (separately from the above): asked whether the
   Air held its own independent copy before deleting the Dropbox-synced
   original — the owner's answer was that it does not; the Air was reading
   this SAME synced file, not a separate copy, so deleting it would have
   removed the Air's only copy too. `app/android/key.properties` therefore
   stays on disk (still gitignored, still physically inside the Dropbox-synced
   tree — the thing this whole fix was about) until the Air has its own local
   `~/keys/spacesyntaxapp/key.properties` (copy the still-present Dropbox file
   there once on that machine, the same way it was done here), at which point
   the synced copy can finally go. Whoever is next on the Air: do that copy
   before pulling this repo's `build.gradle.kts` change, or an Android release
   build there will silently fall back to debug signing (loudly, at least —
   see item 2) until it's done. Rotation: the owner will
   cut a fresh upload key before the first Play upload (punchlist L-item),
   since this one's password sat in a synced file for an unknown stretch —
   cheap and clean rather than trying to reason about who might have seen it.
2. The fallback now checks both — file present AND its named keystore
   actually resolving on this machine — before trusting the upload config,
   and logs a loud `WARNING:` naming exactly what's missing when it falls
   back to debug signing, instead of failing confusingly or succeeding
   quietly with a stale path.
3. **A genuine Android release/Play build on this Mac still needs the
   upload key itself present at the new path** — either generated here fresh
   (see rotation above) or Android Play builds stay the Air's job. The
   toolchain itself is proven working; nothing Android has shipped yet.

### AUDIT 2026-08-29 — read `docs/audit-2026-08-29.md` (+ PDF) before scaling further

Full codebase audit for the largest-network goal. The numbers are right and the
security posture is clean; what is not tight is memory at scale, which is SIX
spikes at different stages of a run, not one. In fix order:

1. **C1 (correctness, mine, this week)**: resuming a batched analysis with a
   different `radii_per_pass` double-counts radii — the checkpoint records the
   group index but not the grouping, and the grouping is chosen from free memory
   at the time. Persist the batch size in the checkpoint; refuse a mismatch.
   Has not bitten (no checkpoint has been resumed yet). Fix FIRST.
2. **H1** extract parse keeps every OSM tag; engine reads ~12 keys → 1.4 GB
   spike for a 142 MB extract. Whitelist at parse + strip in build_cells.py.
3. **H2** `network_coords` builds the whole preview as a JSON tree across the
   FFI, on top of H1. Stream to raw_network.json; read as typed arrays.
4. **H3** `buildStudySidecars` reads the payload as a Dart STRING for the
   thumbnail (~1.5 GB transient for Chicago) at library open — and the ATL2
   bump makes every big study rebuild on next open. Derive from AtlasData.
5. **H5** worker state re-allocated per chunk (~2 GB alloc+zero × 60 chunks);
   pool it; cap workers from the device budget.
6. **H6** pre-flight never checks free disk — on macOS that IS the memory
   ceiling and it is what killed the LA run.
7. **H4** results screen: object + 55-entry map per segment (~1 GB at 266k) and
   a draw call per segment per frame. Typed arrays + one path per class.
Medium/low items (estimator 3.6× over, per-frame recompute, zip import
unbounded, tile disk cache unbounded, stale jniLibs ABIs, no read timeouts,
string interning, checkpoint read speed, lints, stale doc copies) are in the
audit with fixes and effort. Measurements are in its Appendix A.

### What the app does now

Library with thumbnails, sorting and first-run pin screen · foreground-network
filter (NACH threshold across all radii) · straighten tool · atlas with
before/after cleaning pages showing every rule action and the editor's own
symbols · 7-class spectrum with real value ranges · dark map ground with the
satellite strength set by the on-screen slider · pins and corrections synced
across the owner's own devices · phone actions in a bottom bar with Export in
thumb reach · all 1,027 pre-built map cells published.

### THE THING THAT MATTERS MOST — FIXED 2026-08-23 (later that day)

**The finite-radius defect is closed, and choice closed with it.** Both sides
holding identical segment maps on the real Alabang network, 14,656 segments,
all matched:

| radius | NC | TD | CH | verdict |
|---|---|---|---|---|
| **Rn** | PASS exact | 9.7e-08 | 5.9e-08 | **ACCEPTED** |
| **R1200** | PASS exact | 6.4e-05 | **0.000e+00** | **ACCEPTED** |
| **R400** | PASS exact | 6.4e-05 | **0.000e+00** | **ACCEPTED** |

Spearman 1.000000000 on every measure at every radius. All four synthetic
fixtures (tee, line, grid, irregular) ACCEPTED at Rn, R100 and R250 — twelve
runs, thirty-six measures, no failures.

This is the first full pass on real data at a finite radius, and the first pass
of any kind for CH on a network with cycles.

**What the defect was.** depthmapX applies a metric radius to the whole ROUTE:
it carries a per-radius coverage bitmask through the traversal and finds the
least-turning route *among routes that stay within r*. We computed one
unrestricted least-turning route and then discarded destinations beyond r, so
every street reachable within r only by a turnier way round was thrown away —
9% of them at R1200, low for 13,390 segments and high for none.

**What fixed it.** `core/ss-core/src/analyze.rs` is now a port of
`salalib/segmmodules/segmtulip.cpp`, not a reimplementation of the idea: the
bucket queue indexed by whole angular bins, the coverage/uncovered bitmasks, the
`audittrail` fields, salalib's direction semantics, its within-bin ordering
(descending metric distance, popped from the back, last-in first among exact
ties), and its leaf-walk choice accumulation. The rule is written up as spec
§8.1a. `segment.rs` now also sorts each junction's arms by target index, which
is the order salalib's `std::map` gives it — that is the last tie-break.

**CH was downstream of the radius, as suspected.** The handoff's own guess was
right: "suspect this is downstream of the radius bug and should be re-measured
AFTER that is fixed". The 1.60x at Rn was the traversal, not the accumulation,
and porting the traversal fixed both at once. No change was needed to the
counting rule.

**The angular-quantisation suspicion was WRONG — closed.** The handoff suspected
our `floor((theta/90) * 256.5) / 256` differed from salalib's
`floor(angle_units * bins * 0.5)` at non-right angles. It does not. segmtulip.cpp
line 302 does `tulip_bins /= 2; tulip_bins += 1;` BEFORE using it, so with
tulip-1024 the working bin count is **513**, and `floor(x * 513 * 0.5)` IS
`floor(x * 256.5)`. Same formula. Verified against the source; also confirmed by
the real-network passes, which contain thousands of oblique junctions. Do not
re-open this.

### Two rig defects this uncovered — both fixed, both were hiding real precision

The engine reached the oracle only after these; they are worth knowing because
each made a correct engine look wrong.

1. **The DXF hand-off was rounding coordinates to 6 decimals** (`{:.6}`).
   depthmapX's `Point2f` is double, so it was reconstructing our geometry a
   micron out — invisible until a segment sits on a radius boundary or two
   routes tie on distance, and then it decides the tie the other way. At R1200
   that was one destination missing from one origin, which cost 51 segments one
   unit of choice each; at R400, twenty segments. Writing `{}` (Rust's shortest
   exact round-trip) took CH from 51 wrong segments to **zero**.
2. **The geometry matcher assumed 2-decimal inputs.** It bucketed on all four
   rounded coordinates and probed ±1 cm on both points together, so raising our
   export precision lost 2,800 pairs. It now buckets one endpoint on a 1 m grid,
   checks both cells, and tries both orientations — because `endpoints()` orders
   the two ends by coordinate, and where the ends differ only in the micron the
   two sides round that comparison opposite ways and list the same street back
   to front. That last one was the final 2 unmatched segments.

Also: `results_vehicular.csv` was writing `length_m` to **one decimal place**, so
the rig could not see the engine's real lengths at all (it looked like a 5 cm
disagreement that did not exist). Now 3 dp, coordinates likewise.

### Performance: no regression — it got FASTER

Same machine, same extract, 9 radii (400–5000 + Rn), old engine from 9601b76
against new:

| network | radii | old | new |
|---|---|---|---|
| 5,137 segments | 9 | 1.1 s pipeline | **0.7 s** |
| 14,656 segments | 9 | 7.9 s pipeline | **4.6 s** |
| 33,230 segments | 6 | 56.8 s pipeline | **36.7 s** |

The last row is the device workload (issue #6's ~6 min stage 3), so expect
roughly 4 minutes on the phone rather than 6.

The traversal does more work — each street can be settled once per radius — but
the accumulation does far less. salalib rescans all n segments per radius per
origin; we keep the reached set per radius as the traversal fills it, and for
small radii that set is tiny. The coverage mask is also why the extra radii are
nearly free: a route valid for six radii is carried once and splits only where a
radius boundary cuts it.

### Choice (CH) — the old second problem, now closed

Was ~1.60x depthmapX at Rn on the real network with Spearman 0.979. Now exact.
Nothing in the accumulation changed. Delete any plan to fix it separately.

### Hypotheses tested and REJECTED (do not repeat)

1. Per-direction trees (one node per segment per direction of approach):
   Spearman fell to 0.935, magnitudes inflated ~2.6x. Count over SEGMENTS.
2. Insertion-order tie-breaking (oldest-first among full ties): no change.
   Note the reading was backwards anyway — `insert_sorted` uses `upper_bound`,
   so a new equal entry goes AFTER the existing ones and, popped from the back,
   the LAST discovered settles first. The engine now does that.
3. Far-end vs centre distance for queue ordering: no change on right-angled
   fixtures. It is nonetheless correct and the engine now carries both — far end
   for ordering and accumulation, centre for the radius test.
4. Chord-flattening to match depthmapX's straight segments: WRONG DIRECTION. It
   destroyed 105 pairs of streets that bow apart and 30 closed loops. Split at
   bends instead — `--straight` does that.
5. Angular quantisation differing at oblique angles: WRONG, see above.

### The oracle rig

```
tools/oracle-run.sh <extract.json> <lat> <lon> <study_m> [radius]
```

Runs this engine and depthmapXcli v0.9.1 on the same segment map and applies the
methods-spec §12.2 test. depthmapXcli is at `~/.local/bin` (macos_arm64, sha256
070ffa04c923508cd101ff349a56632b8bffc7a4d59ae5ac735cb9e5f48e4704).

- `ss-cli --straight` (rig only, never the app) makes the engine adopt
  depthmapX's segment definition: `Net::split_at_bends` cuts every polyline at
  its bends and dedupes coincident legs. Without it, 2,422 of Alabang's 5,137
  segments are bent and the two tools analyse different networks.
- A finite radius is now testable and MUST be tested: pass it as the last
  argument and the rig asks the engine for exactly that radius. Rn passing is
  NOT evidence the finite radii are right — that is precisely how the radius
  defect hid for eleven builds.
- Fixtures: `fixtures-tee.json` (tree), `fixtures-line.json`,
  `fixtures-grid.json`, `fixtures-irregular.json` (cyclic). All four ACCEPTED at
  Rn, R100 and R250. `tools/make-atlas-fixture.sh` builds a real-network fixture
  from the cells.
- The rig matches segments by geometry with a 5 cm tolerance, bucketing one
  endpoint on a 1 m grid and trying both orientations. It no longer assumes
  either side's decimal precision — it did, and silently lost 2,800 pairs when
  ours improved.
- It skips segments where depthmapX writes total depth −1, which is its way of
  saying "this street reaches nothing but itself" (segmtulip.cpp:614), not a
  depth. We report the real 0.

**Oblique junctions are now covered.** The real-network runs contain thousands
of them and pass exactly, which retires the old worry about angular
quantisation at non-right angles (see above — it was never a real difference).
What is still NOT covered by any fixture: one-way streets, and networks with
disconnected components larger than a single stub.

### Things that will bite whoever picks this up

- **Uploading needs nothing from the owner.** `./tools/build-ios.sh` then
  `./tools/upload-ios.sh`. API key in `~/.appstoreconnect/private_keys/`. Check a
  build with `python3 tools/asc-status.py <n>`. Capabilities and profiles are
  scriptable via `tools/asc-api.py` — do NOT send the owner to the portal.
- **Release signs MANUALLY** against profile "SpaceSyntaxApp App Store".
  `flutter build ipa` archives under AUTOMATIC signing by default and will grab a
  wildcard dev profile with no iCloud capability.
- **The build gates have caught more real defects than Apple has.** A build-8
  binary nearly shipped as 13; a build-16 archive nearly shipped as 17. Both from
  stale artefacts surviving a failed step. Never weaken them.
- **Studies carry sidecars** (`atlas.bin`, `thumb.json`, `raw_network.json`,
  `cleaning_marks.json`). The library and atlas read those and must NEVER reopen
  `engine_out.json`: parsing a 33k-segment payload costs a transient 345 MB.
- **Map cells are sharded by latitude band** (`extracts-b5/-b10/-b15`) because a
  GitHub release caps at 1000 assets.
- **`git add -A` after a docs edit will sweep up unrelated source changes.** It
  did, and a substantive commit went in labelled "Docs".

### The community write-up

`docs/porting-depthmapx.md` (+ PDF, + a shareable HTML version) explains the port
in plain terms for the Space Syntax community — the two readings of a radius, how
salalib's traversal actually works, the five traps, and what the change does to a
foreground network. Owner intends it as the basis of a Space Syntax Symposium
paper. Keep it current with the engine; it is the public face of the validation.

### Roadmap now the radius is fixed

R16/issue #1 (the rig) is built, found a real defect, and has now signed the
engine off against the oracle on real data at three radii. Next: R1 gate counts
and best-fit radius (#20), R2 attraction reach (#22), R3 more measures (#19).

**Before any of that, two things need the owner:**

1. **Old studies still hold pre-25 numbers.** ~~Someone has to decide whether old
   studies are marked stale, re-run silently on open, or left alone.~~
   **DECIDED 2026-08-27: mark them.** Implemented (uncut, for build 26):
   meta.json now carries `engine_build` (see `engineNumbersBuild` in
   pipeline.dart — bump ONLY when engine changes make saved numbers
   non-comparable); studies with results and no/lower stamp show "re-run
   needed" in the library and get a re-run/open-anyway dialog on open, with
   re-run routed through the pin screen so fetching works anywhere on earth.
   The stamp does NOT travel over iCloud sync (CloudStudy carries setup only),
   so each device keeps its own truth about its own results. Same session
   (2026-08-27): GPS "use my location" buttons on the pin screen and region
   downloader (new lib/location.dart, geolocator dep,
   NSLocationWhenInUseUsageDescription added), motivated by owner running
   studies in Chicago — which otherwise already works via the Overpass
   fallback and auto-UTM. Chicago field-testing build 25 also surfaced two pin
   screen defects, both fixed for 26: typed coordinates never moved the map
   (one-way binding — looked like a fetch failure), and an all-empty Overpass
   result reached the engine instead of a plain "check the coordinates" error.

   **BUILD 26 SHIPPED 2026-08-27 FROM THE MACBOOK AIR (LRP-MBAir-M4-2),
   owner-directed.** The Air is now a full build machine: Xcode 26.6 +
   iOS 26.5 platform, Flutter 3.47.2 at ~/dev/flutter, ASC API key "MBAir
   2026" (XN2N734Y8J, App Manager) in ~/.appstoreconnect/private_keys/ with
   upload.json. Signing story, important for whoever ships next: each machine
   holds its OWN Apple Distribution certificate (new tools/asc-make-cert.py
   creates one via the API — CSR generated locally, private key never leaves
   the machine; App Manager role sufficed). The profile "SpaceSyntaxApp App
   Store" was REGENERATED 2026-08-27 to include every distribution cert on
   the account, so the mini's manual-signing flow still works unchanged.
   Upload was fully headless at last: archive with CLI overrides
   (CODE_SIGN_STYLE=Automatic 'CODE_SIGN_IDENTITY=Apple Development'
   DEVELOPMENT_TEAM=34HB2Y7F9A -allowProvisioningUpdates -authenticationKey*),
   ship gate 9/9 on the archive binary, iCloud entitlement verified, then
   -exportArchive with signingStyle manual + signingCertificate "Apple
   Distribution" + the named profile, destination upload. Cloud-managed
   DISTRIBUTION signing via API key needs Admin role and fails with an App
   Manager key ("Cloud signing permission error") — the per-machine
   certificate route above is the one that works.

   **MEMORY ENGINEERING (2026-08-28, owner-directed after the Chicago R10k
   OOM at 211k segments — "engineer this to sip ram").** stage_normalize now
   accepts `payload_path` in its opts: the engine streams engine_out.json to
   disk one segment at a time (write_payload_streaming in ss-ffi/lib.rs,
   sharing seg_feature with the in-memory path so they cannot drift) and
   returns only the header. Without payload_path the old full-string return
   still works (ss_run_study, tests). The sealed stage_analyze now returns
   counts only — it used to build the entire payload so the app could read
   two integers. Dart side: pipeline + both re-run paths pass payload_path
   and parse from the file (parseStudyFileBg); saveStudy takes null payload
   when the engine wrote the file. Measured at 211k x 11 radii on the Air:
   engine RSS 1.1-2.3 GB, fully parallel (~900% CPU). Numbers untouched —
   no analyze.rs changes; all 27 Rust + 6 app tests green. Remaining P3
   items in the punchlist (radius batching, binary results format, extract
   streaming). tools/cli2study.py packages a ss-cli output directory as a
   saved app study — same engine, so a desktop run IS an app run; built to
   deliver the Chicago R10k+Rn result the app could not yet survive.

   **ANDROID BUILD EXISTS AND RUNS (2026-08-29, owner-directed).**
   `tools/build-android.sh` cross-compiles the engine with cargo-ndk into
   `app/android/app/src/main/jniLibs/<abi>/libss_ffi.so` (gitignored; arm64
   by default, `all` adds armv7 + x86_64), runs the same nine-symbol gate on
   the .so, builds the APK, and asserts the INTERNET permission survived into
   it. Four Android-specific defects were fixed to get there, all of which
   would have shipped a broken app: (1) **Flutter injects INTERNET only into
   DEBUG manifests** — a release build fetches nothing, silently; it is now
   declared in the main manifest and gated in the build script. (2) Storage
   came from the iOS container trick (`Directory.systemTemp.parent`), which
   on Android is the PURGEABLE CACHE — new `lib/paths.dart` resolves the root
   once before runApp (`initPaths`), keeping Apple platforms byte-identical
   and using path_provider elsewhere. (3) engine.dart asked for a `.dylib`;
   Android needs `libss_ffi.so` by bare name from jniLibs. (4) The device
   budget had no Android implementation — MainActivity.kt now serves the same
   channel (availMem capped by largeMemoryClass; note Kotlin needs
   `result.success(...)` where Swift takes `result(...)`, and totalMem must
   travel as Long or it overflows Int).
   VERIFIED END TO END on a Pixel 9 emulator (API 36, arm64): onboarding →
   pin screen with live Esri tiles → real budget reading (604 MB) → all four
   pipeline stages including the chunked traversal with milestone saves →
   results screen with the five measures, the broken study circle and the
   faded buffer. Toolchain on the Air: JDK 17 at ~/dev, SDK at
   ~/Library/Android/sdk (NDK 28.2.13676358), AVD `ss_pixel`.
   **PLAY INTERNAL TESTING PREPARED (2026-08-29).** Owner already holds a Play
   developer account (fee + ID verification cleared). `tools/make-android-key.sh`
   created the UPLOAD key at `~/keys/spacesyntaxapp-upload.jks` with its
   password in `app/android/key.properties` — both gitignored, neither ever
   committed (checked). **Correction, 2026-09-18: this entry's "both outside
   the Dropbox folder" was wrong for key.properties** — `app/android/` is
   inside the Dropbox-synced repo, so a gitignored file there still syncs to
   every machine on the account; it did, and its plaintext password went
   with it. Fixed the same day: key.properties now lives at
   `~/keys/spacesyntaxapp/key.properties`, genuinely outside the repo. See
   that day's entry above. build.gradle.kts
   signs release with it when present and falls back to debug signing when
   absent, so a fresh clone still builds something installable that Play will
   correctly refuse. `tools/build-android.sh play` produces a signed AAB with
   all three ABIs and gates it: INTERNET present, nine engine symbols per ABI,
   jarsigner verified. NOTE the manifest check needs different readers per
   format — an APK's manifest is binary XML with a UTF-16 pool (aapt2 decodes
   it), an AAB's is protobuf with UTF-8 (strings finds it); one reader for both
   silently passes the AAB and fails the APK.
   Launcher icons are generated from the one source artwork
   (ios/.../Icon-App-1024) into legacy mipmaps plus an adaptive icon
   (full-bleed foreground over #0C1015), so iOS, macOS, Android and the Play
   listing all show the same mark. Android launchers cache icons hard: after
   changing one, `adb uninstall` before installing or you will keep seeing the
   old icon and think the build is wrong.
   `docs/play/` holds the listing copy, the recommended App-content and Data
   safety answers with their reasoning, the 512 icon, the feature graphic and
   four padded screenshots (the emulator's 9:20 is TALLER than Play's 9:16
   limit, so they are padded sideways, never cropped).
   STILL OWNER-ONLY: create the app in Play Console, complete App content,
   upload the AAB, add internal testers — and host `docs/play/privacy-policy.md`
   at a public URL, which the private repo cannot do.
   iCloud sync has no Android equivalent; the app stays local there by design.

   **macOS BUILD EXISTS (2026-08-28, owner-directed).** `tools/build-macos.sh`
   builds foreground.app with the engine as a dylib in Contents/Frameworks
   (engine.dart tries that path first), gates the same 9 symbols, and
   re-signs preserving entitlements. The macOS sandbox is ON deliberately —
   it gives the app an iOS-like container so every storage path works
   unchanged; turning it off would put studies in purgeable system temp.
   Location + network entitlements and purpose strings added. Verified: app
   launches, container created, and the FFI bridge test passes on the host
   (real extract through the dylib). Known gaps: pin/correction iCloud sync
   is iOS-native code, so the Mac app is local-only for now (degrades
   gracefully; port the channel to MainFlutterWindow/AppDelegate to fix);
   the ad-hoc signature runs on the building Mac only — sign with the
   Developer ID identity (already in this keychain) to copy to other Macs.
   Installed at /Applications/foreground.app on the Air.

   **BUILD 27 SHIPPED 2026-08-28 (same machine, owner-approved).** Foreground
   filter became a switch (tap toggles at 75%-of-range default, long-press
   opens the tuning sheet; sheet no longer stretches full-height — the panel
   Column needed mainAxisSize.min); radius chips R4000 and R10000 added (the
   engine takes radii as data, no engine change). GATE LESSON, do not
   relearn: raw `xcodebuild archive` does NOT re-read pubspec.yaml — the
   build number comes from ios/Flutter/Generated.xcconfig, refreshed only by
   a flutter tool run. A version-27 pubspec archived as CFBundleVersion 26
   and was uploaded before the gate caught it. Apple does NOT refuse
   duplicates: Xcode's exportOptions default `manageAppVersionAndBuildNumber`
   silently RENUMBERS them — the stale archive became build 27 and the
   correctly-stamped re-cut became build 28, so ASC holds 27 and 28 with
   IDENTICAL code (verified via the builds API). ExportUpload.plist must
   carry `manageAppVersionAndBuildNumber = false` so a numbering mistake
   fails loudly instead. After ANY pubspec version bump run
   `flutter build ios --config-only`, and the gate checks CFBundleVersion
   equals the intended build BEFORE export, alongside the 9-symbol count and
   the iCloud entitlement. Apple's ITMS-90683 advisory (geolocator's SDK
   references the Always-location API) is fixed by the
   NSLocationAlwaysAndWhenInUseUsageDescription key added to Info.plist for
   the next build — the app never requests Always.
2. **Licence.** Owner has decided: free app, GPLv3, source opened. That resolves
   the copyleft question. What remains is the narrow App Store / GPLv3 conflict —
   methods-spec §0.3. Recommended: write to Tasos Varoudis for an App Store
   exception. Not yet done.

### 2026-09-20 — the walkable network, branch `walkable`, engine and app both closed — not merged, not in any build

Punchlist P21. Full brief and every step's own report:
`docs/pedestrian-network-2026-09-20.md` (steps 0-2d, engine),
`docs/walkable-step3-2026-09.md` (step 3, the app) and
`docs/walkable-step3b-and-4-2026-09.md` (step 3b + 4). Owner decision: two
networks chosen per study on the pin screen — *Streets for vehicles*
(default, today's network, unchanged) and *Everything walkable* (squares,
footways/paths, twinned carriageways, every island that touches the study),
never a tick added to the vehicular one.

**Engine (core/ss-core, core/ss-ffi):** `GraphVariant::Pedestrian` selection,
cleaning and exports; squares (S1-S4/R-AREA) opened by joining drawn
entrances or, failing that, a star/spine from nearby kept lines, judged by
exact point-in-polygon on the FINAL network (not by intent) so a failure is
reported with its actual reason, never hidden behind an optimistic log;
shadow-footway exclusion (F1g: an untagged footway beside a kept street for
most of its length is that street's own sidewalk, on by default, its own
switch); islands kept when at least 500 m and within reach of the study,
analysed within themselves. Vehicular output byte-identical to pre-P21 `main`
at every step (`ss-cli` depends only on `ss-core`, so this holds by
construction for the app-only steps below too); `analyze.rs` never touched.

**App (app/lib, plus two lines each of `AppDelegate.swift` and
`MainFlutterWindow.swift`, the only native change):** `graph_variant`/
`exclude_shadow_footways` threaded through every carrier (StudyParams,
meta.json, cloud, transfer, move-pin, rerun); study identity gets a `_ped`
suffix so both variants coexist at one pin; the pin screen's two-way control
and shadow switch, a squares-missing region warning; Library badge, results
header/legend/footers and export/atlas naming read the variant; **Run as
walkable/vehicular network…** opens a full sibling study (its own Move pin
and route tracing wired to itself, not the study the sheet was opened from);
Regions gained **Update squares** for an area downloaded before squares
existed; the pre-run size estimate, once a map is on disk, counts the real
junction-to-junction segments the engine's own graph would build (a
simplified Dart mirror of `osm.rs`'s classify() plus a degree-based split at
shared nodes, not the engine's own code) — step 4b's correction, after a
single calibrated constant was found to under-predict Venice by 2.7x; real
counting lands within 9-28% on three of four run-matrix cities (Singapore
stays 86% high, its own data unusually duplicate-heavy). With no map on disk
yet, the density guess still applies, tripled for a walkable study, with a
plain caveat. **iCloud**: a walkable pin syncs under its own `studyw:` key
(both native sides already pass through only `study:`/`studyw:` keys) so a
device on build 38 or earlier — there is no build 39, this is build 40 —
never sees a variant it cannot run — the two Swift lines above are that
filter, typechecked against the real SDKs (`xcrun swiftc -typecheck`), never
built.

**Gate, every step:** engine 94 tests (native + `x86_64-apple-darwin`);
`flutter analyze` clean; `flutter test` 106/7 three times (was 70/7 before
step 3, 101/7 before step 4b's own new tests); vehicular byte-identity on Singapore and Barcelona re-measured
against pre-P21 `main` at step 3b/4b's own stop, not merely inherited from
an earlier step; `pubspec.yaml`, `ios/`, `macos/`, `android/`, `tools/build-*`
untouched except the two named Swift lines.

**Known limits, accepted for v1** (both flagged by the coder, confirmed on
review): the network label the app displays is read from meta.json, not the
payload itself — the fast `results.bin` sidecar (the path a finished study
almost always opens through) carries no variant of its own, and extending its
format was out of scope for the app-only steps; sidewalk/shadow exclusions
show as kilometres in the results screen's cleaning sheet, not as their own
marks on the cleanup map or atlas — `ss-core` logs no position for that
exclusion (only R-AREA's square outcomes do), and that is a `core/ss-core`
follow-up, not an app one; the on-disk size estimate is a real count, not a
perfect one (see the gate paragraph above for the per-city spread).

**Not yet done:** merging `walkable` into `main` and cutting build 40 (the
`pubspec.yaml` version bump, `1.0.0+38` → `1.0.0+40` — there is no build
39 — happens at that point, not before) — see
`docs/build-40-change-summary.md` for the ship-gate list and what changes for
the owner. Standing rule unchanged: no build is cut/uploaded without the
owner's review of the full change summary.

### Known stale

Everything below section 0a describing pre-build-14 state is history, kept for
the reasoning. `cleanup-corpus-survey.md` predates the straighten work. The
punchlist is current to build 34; the methods spec is current to build 25 and
does not yet describe radius batching (§8.1b to write) or results.bin. The
"SpaceSyntaxApp Docs" folder's .md copies are stale (23 Aug) — the repo's docs/
is the single source; its PDFs are regenerated from there.
---

## 0. DESIGN DECISIONS — ANSWERED BY OWNER 2026-08-21 (do not re-ask)

1. **Progress preview coloring**: NC at the **smallest selected radius**
   (engine sorts radii ascending, so nc_preview's "first radius" already is).
2. **Atlas PDF**: **A4 landscape; all NACH radii in sequence, then all NAIN.**
3. **Variant runs**: **separate runs.** IMPORTANT NUANCE: the vehicular
   variant must ALSO analyse the pedestrian radii (400–1200) on its (simpler)
   segment network — for cross-variant verifiability. i.e. NEVER filter the
   radius set by variant; both variants run the user's full radius selection.
4. **Comparison**: **A/B flip on one viewport on-device; side-by-side when
   printing/exporting** (comparison pages in PDF exports render the two
   studies side by side).
5. **Urban-footprint Rn**: stays deferred, but owner points out urban-boundary
   definition is an active research question in the community ("the
   mathematical edge"). Literature reviewed 2026-08-21: Gil 2017 (EPB) edge
   effects — our 2×Rmax buffered-boundary practice is the mitigation it
   recommends; percolation-based city delineation (Arcaute et al.);
   natural-cities/head-tail (Jiang); GHSL Urban Centre Database is the most
   practical external boundary source for a future release. Treat as a
   research-informed roadmap item, not a simple dataset gap.
6. **Extract coverage** (additions to the proposed set): wider NCR/Calabarzon,
   **Metro** Cebu, **Metro** Davao (metro scope, not city-only), Baguio,
   Iloilo, CDO, Bacolod, Legazpi, Naga, Puerto Princesa, Dumaguete,
   Tuguegarao, Subic+Olongapo, Clark+Angeles.
Standing rule unchanged: no build is cut/uploaded without owner's review of
the full change summary.

---

## 1. What this project is

On-device space syntax analysis app, named **SpaceSyntaxApp** everywhere
user-visible (owner decision 2026-08-28 — "Foreground" was taken; the
foreground network remains the FEATURE the filter is named for). The bundle id
stays `dev.leandrop0x.foreground` FOREVER: it is invisible plumbing, and
changing it would orphan the App Store record, the TestFlight history and the
iCloud sync container. Pin → OSM street network → automatic cleaning →
tulip-1024 angular segment analysis (NACH/NAIN, radii 400–5000 m + Rn) →
results on satellite imagery → auditable exports. Rust engine + Flutter iOS.
Goal: a hardcore MVP credible to the Space Syntax research community.
depthmapX/salalib is the numerical oracle (spec §0.2) — numbers are "plausible,
not validated" until the checking rig (issue #1) runs.

## 2. Repos, accounts, machines

- **Main repo**: github.com/leandrop0x/space-syntax-app (PRIVATE). Local:
  `~/Dropbox/LRP48GBMiniWorking/space-syntax-app`. HEAD at handoff: `8b12dd5`.
  - `docs/` methods-spec.md (+pdf) — THE methods contract; HANDOFF.md (this).
  - `core/` Rust workspace: ss-core (engine), ss-cli, ss-ffi (C ABI).
  - `app/` Flutter app. `design/` mockups (10-screen board + PDFs).
- **Extracts repo**: github.com/leandrop0x/ss-extracts (PUBLIC, ODbL). Static
  pre-built network cells (0.05° grid, Metro Manila, 136 cells ≈26 MB) on
  release tag `extracts`; weekly GitHub Action (Mon 02:17 UTC) rebuilds from
  Geofabrik PH; experimental Overture converter + `extracts-overture` lane
  (UNVALIDATED — issue #5/#11).
- **Apple**: team `34HB2Y7F9A` (LEANDRO NICHOLAS POCO), bundle
  `dev.leandrop0x.foreground`, ASC app "SpaceSyntaxApp" SKU spacesyntax-001.
  Xcode signed in; TestFlight internal group **Consilio Core** (owner is
  tester); second group "LRP Core Test" exists.
- **Machine**: M-series Mac mini 48 GB ("LRP48GBMini"), macOS 26.5, Xcode 26.6
  (26.5.1 SDK, iOS 26.5 runtime installed), Rust via `~/.cargo/bin`, Flutter
  3.47.1 at `~/dev/flutter/bin` (PATH via .zshrc), gh CLI at `~/.local/bin/gh`
  (authed, workflow scope granted, `gh auth setup-git` done). Simulators:
  iPhone 17 Pro `1919A5CE-4D74-42F8-A839-B15022CDBCA4`, iPad Pro 11
  `53E2DE01-49F5-468F-B4E1-755B2A51C9F6`. iOS Simulator MCP panel works
  (attach/tap/screenshot; pass `udid` when two devices booted).
- **Artifacts (claude.ai)**: mockup board `b8e767bd-…` ("Space Syntax Mobile
  UI"), methods spec `ca75adac-…`.

## 3. Build & ship workflow (proven, use exactly this)

```bash
# engine libs after any Rust change:
cd core && ~/.cargo/bin/cargo test --release          # must be green
~/.cargo/bin/cargo build --release -p ss-ffi --target aarch64-apple-ios
~/.cargo/bin/cargo build --release -p ss-ffi --target aarch64-apple-ios-sim
cp target/aarch64-apple-ios/release/libss_ffi.a target/ss-ios/iphoneos/
cp target/aarch64-apple-ios-sim/release/libss_ffi.a target/ss-ios/iphonesimulator/

# app: sim verify
cd ../app && flutter build ios --simulator
xcrun simctl install <UDID> build/ios/iphonesimulator/Runner.app

# ship (bump version in pubspec first: 1.0.0+N)
flutter build ipa --release
# SHIP GATE — never skip; count must equal EXPORTED SYMBOL COUNT (now 9):
xcrun dyld_info -exports build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app/Runner \
  | grep -cE "_ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)"
xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive \
  -exportOptionsPlist /tmp/ExportUpload.plist -allowProvisioningUpdates
```
`/tmp/ExportUpload.plist` = {method: app-store-connect, destination: upload,
teamID: 34HB2Y7F9A, uploadSymbols: true} — recreate if /tmp cleared.
**OWNER RULE: present full change summary and get explicit approval BEFORE
cutting/uploading a build.** (Instituted 2026-08-21.)

## 4. Hard-won platform lessons (do not relearn these)

1. **Xcode 26 ld exports nothing from executables** → FFI symbols must be
   explicit: Release.xcconfig `OTHER_LDFLAGS = $(inherited) -force_load
   ".../$(PLATFORM_NAME)/libss_ffi.a" -Wl,-exported_symbol,_ss_… (each)` +
   `STRIP_STYLE = non-global`. ONE line only — a second OTHER_LDFLAGS line
   silently overrides the first. Debug/sim builds run app code from an
   unstripped side-dylib, so simulators NEVER catch symbol problems → ship gate.
   **When adding an FFI fn: add to Release.xcconfig exported list AND the gate
   count.** Current symbol count: **9** (added ss_stage_analyze_chunk, then ss_route).
2. **Memory**: iPhone ≈3 GB budget. The O(origins×network) accumulator bug
   (fixed 3385f18) jetsam-killed phones while passing on the 48 GB Mac —
   watch for any per-origin × network-sized allocations. Rust panics are
   trapped (catch_unwind + hook) → red on-screen errors; a hard crash with no
   red box = OS memory kill.
3. **Dart isolates**: closures inside State async methods capture unsendable
   async frames — always use TOP-LEVEL wrapper functions for Isolate.run.
4. simctl env vars don't reach GUI apps; iOS strips HOME → test hooks use flag
   files in the container (`Documents/ss_autorun`), container root =
   `Directory.systemTemp.parent`.
5. Overpass public servers are unreliable → static cells first
   (missing cell = 404 = legitimately empty water/rural, NOT an error — fixed
   in build 8), tiled "sipping" Overpass fallback (4 mirrors, backoff).
6. Recursive union-find risks iOS stack overflow → iterative (done).
7. Dropbox: build dirs are marked com.dropbox.ignored; the 312 GB
   .dropbox.cache/old_files purge (user-approved) fixed the disk crisis.

## 5. Methods decisions (spec docs/methods-spec.md is canonical)

- Mirror depthmapX exactly; tulip 1024; unweighted NACH/NAIN (HYT 2012).
- Fetch rule (owner's practice): **map extent = 2 × R_max finite**, floor
  study+R_max; study/reporting radius = R_max; radii-first UX (no separate
  study-area choice).
- Cleaning auto + audit log; user **gates** = manual cuts (depthmapX-unlink
  equivalent, R-GATE rows). Private/gated roads toggle (R4.1).
- **Pedestrian variant (Phase A, in repo)**: twins KEPT, footways/paths/steps
  included, no slip-removal, roundabouts collapse, foot=no excluded, trunk
  needs foot=yes. Vehicular unchanged.
- Display = Web Mercator (tile alignment); ANALYSIS = UTM (EPSG from pin;
  PH = 32651). Never measure in display space.
- ODbL: exports carry attribution; commercial use fine; public redistribution
  of bundles must stay open. Esri World Imagery free-with-attribution
  (owner vetoed paid imagery; formal API key still TODO before scale).

## 6. Build history (TestFlight)

1.0.0 (1) first upload · (2) cancelled · (3) radii-first+iPad · (4) static
extracts (+device still broken) · (5) FFI symbol fix — first device-working ·
(6) staged pipeline + panic trapping · (7) **memory fix — first successful
full on-device run** (29,059 segs, 6 radii, ~6 min stage 3, iPhone) ·
(8) water-cell 404 fix + provenance on Load card + share-sheet zip export
(share_plus + archive — first native plugin, SPM handled it) ·
(9) **UPLOADED 2026-08-21 evening, owner-approved**: live stage-3 progress
(Phase B), cleanup inspector (Phase C), credits screen, cleanup overhaul
(R6.0 dupes, R6.4c healing, twins off, full audit), oracle alignment (tulip
floor(x*256.5)/256, unhalved choice, NAIN=NC^1.2/(TD+2)). NUMBERS SHIFT vs
builds 7/8 — old saved studies not comparable. Ship gate caught missing
ss_stage_analyze_chunk export (fixed cc81170; gate now counts 8). Upload
lesson: headless xcodebuild -exportArchive failed "Failed to Use Accounts"
despite GUI signed in — DRIVE XCODE ORGANIZER VIA osascript UI SCRIPTING
instead (works; accessibility granted). TODO: App Store Connect API key
(-authenticationKeyPath) for durable headless uploads — needs owner in
portal once, bring up on a calm day. NEVER hand the owner GUI/terminal
steps (see memory: feedback-never-delegate-technical-steps).
Field validation: owner ran studies at his address on iPhone/iPad; NACH/NAIN
over satellite verified; gates work; cleanup report sheet appreciated.

## 7. CURRENT WORK — punchlist for community MVP (owner-approved scope)

Owner selected: **#4 #5 #6 #7 #11 #12 #14 #15 #16** from the pending table
(= issues #6, #7, #8 + polish + Overture validation + coverage + pedestrian +
comparison + accessibility). Goal: "hardcore minimum viable product to show
the space syntax community."

### DONE — Phase A (engine, commit 8b12dd5, 12/12 tests, libs rebuilt):
- Pedestrian variant end-to-end in engine (selection, cleaning, exports,
  cfg `graph_variant: "pedestrian"`, payload `variant` fields).
- Chunked analysis: `ss_stage_analyze_chunk({count})` → {done,total,complete,
  nc_preview:[[origin,nc]…]}; auto-finalizes at end. NC final per origin;
  CH only valid when complete. Preview line i == segment i (same alive-edge
  iteration order) — relied upon for live coloring.
- Network payloads: `network_props` parallel array {n,h,l} per line (inspector).

### DONE — Phase B (7ee33b6, sim-verified end-to-end 2026-08-21):
stage-3 chunk loop in pipeline.dart (adaptive count ≈ total/60, min 400),
card shows origins done/total + % + LinearProgressIndicator, preview colors
live by NC quantiles (smallest radius; ramp matches results screen; bucketed
paths so 30k lines repaint in 6 draws). ncLive/ncCuts reset on clean re-run;
falls back uncolored if line count ≠ origin count.

### DONE — Phase C (44e6acc, sim-verified incl. tap-inspect + stage-3
concurrency): screens/inspector_screen.dart — full-screen cleaned network
over Esri tiles w/ fade slider, pinch-zoom constant strokes, tap → name/
class/length chip (LineProps from network_props, parsed in _NetPreview).
"Inspect" overlay button on pipeline preview once cleaned. Flutter gotchas
hit: Stack with only a small non-positioned child collapses (wrap
SizedBox.expand); header Column needed mainAxisSize.min.

### DATA — extracts rebuilt for 14 regions (ss-extracts 262ddee): 1,027
cells / 78.7 MB built locally at ss-extracts/cells (gitignored), including
all owner cities. **UPLOAD PENDING — permission classifier blocked
`gh release upload extracts cells/* --clobber`; owner to run it or approve.**
- **D. Export suite (#8)**: share menu (bundle zip | Atlas PDF | snapshot).
  Atlas = pure-Dart `pdf` pkg, vector, one full-bleed page per measure×radius,
  legend+provenance+ODbL footer. Snapshot = RepaintBoundary→PNG→JPEG
  (package:image) + single-page PDF wrap; must bake in Esri+OSM attribution.
  Long-press highlight pins (numbered, persisted per study, render in exports).
  OPEN Qs: A4 landscape vs portrait; NACH-then-NAIN vs interleaved per radius.
- **E. Polish (#7-table)**: dark launch screen w/ icon (replace Flutter
  placeholder in LaunchScreen.storyboard assets); study rename (long-press in
  library, name in meta.json); label button cycles off→names→values.
  Variant toggle on pin screen (Vehicular/Pedestrian chips) + variant badge in
  library/results. OPEN Q: run both variants in one tap? (proposed: separate).
- **F. Comparison (#15)**: select two studies in library → A/B flip on one
  viewport + stats table (mean/max NACH/NAIN per radius each). Built for
  gates-on/off and ped-vs-veh. OPEN Q: A/B flip vs synced side-by-side
  (proposed flip). Also settings screen (gear on Studies): ramp
  Classic/Viridis + map canvas Dark/Light (#16; urban-footprint Rn DEFERRED —
  needs external urban-boundary data; owner informed, awaiting confirm).
- **Data (#11/#12)**: extend ss-extracts BOUNDS to PH metros (Cebu, Davao,
  Baguio, Iloilo, CDO, Bacolod + wider NCR/Calabarzon) — edit build_cells.py
  bounds→list-of-regions, rebuild locally (~3 min after 600 MB PH download,
  script pattern proven), `gh release upload extracts cells/* --clobber`,
  update workflow. Overture: check `extracts-overture` release assets exist
  (CI ran once, unverified); desktop-compare Overture vs OSM cells for owner's
  pin (CLI both, Spearman on NACH), post numbers to issue #5; app source
  switch ONLY if correlation decent.
- Ship as build 9 AFTER sim verify AND owner review/approval (his explicit
  instruction).

### FIELD DEFECT 2026-08-21 — twin merge chops the network (issue #9)
Owner's device screenshots (Filinvest City): dangles, gaps, zigzags. Desktop
ablation proved R6.2 twin merge is the cause (bbox dead-ends 109 raw → 204
current → 118 with twins off; other rules innocent). Per-edge pairing +
overlap gate leaves unpaired carriageway fragments dangling off centerlines.
Also ~97 km of removals unlogged (contract() self-loops) — R6.5 gap; app
summary omits slips/clusters. Options A/B/C in issue #9. ss-cli now takes
calibration flags (--twin-width/--slip-max/--stub-max/--consol-r/
--roundabout-max/--merge-twins/--heal-r). QGIS Space Syntax Toolkit studied
(issue #9 comments): shipped RCL cleaner has NO dual merge (medial-axis
collapse is an unimplemented stub), no roundabout collapse, ratio-based
stubs, snap-HEALS dead-ends.
**RESOLVED 2026-08-21 (owner decision, commit 7c3634d): R6.0 duplicate
removal + R6.4c endpoint healing (5 m) added; merge_twins param default
FALSE (option A); option B corridor/medial-axis merge PENCILLED IN for a
future build (spec §6.2 records it); contract() self-loop drops fully
audit-logged; build no longer drops small components (healing first).
Alabang: bbox dead-ends 204→118 (raw 109); 14/14 tests. App: cleanup card +
report updated; CREDITS SCREEN added (Studies > book icon). Spec + PDF
regenerated. Ships as build 9 AFTER owner reviews change summary.**

### ORACLE ALIGNMENT 2026-08-21 (issue #3 comment; commit 6ea4e2e)
depthmapX/salalib source studied in depth. FIXED: tulip quantisation now
salalib-exact (floor(x*256.5)/256, working bins 513) and choice UNHALVED
(salalib keeps both ordered directions). RIG ADJUDICATES: single-path vs
fractional tie-splitting in choice (salalib = one path, metric tie-break);
TD sentinel -1 vs 0 for isolated segments; stub `-crsl` handling in oracle
prep. RESOLVED (owner ruling, 04a2537): **NAIN = NC^1.2/(TD+2)** adopted, matching
esstoolkit + spacesyntax.online (was (NC+2)^1.2/(TD+2); depthmapX docs'
NC^1.2/TD rejected). NACH agrees everywhere. iOS libs rebuilt with fixes; numbers
in the NEXT build will shift slightly vs field runs (choice ~x2 raw scale,
quantisation ±1 step) — flag in build 9 change summary.

### Open forensic thread
Owner's phone cleanup counts (0 roundabouts/0 stubs/125 twins on "37609
links") differ from desktop/sim (96/875/229 on same-looking counts). Desktop
determinism check PASSED on the sim extract → engine deterministic; phone had
a different cached extract. Provenance now displays on Load card (build 8).
If it recurs: ask for manifest.json screenshot from Files → export_latest.

### FIELD FEEDBACK ROUND 2 (build 9, 2026-08-21 evening) — 11 items triaged
Owner tested build 9 in BGC, Circulo Verde, Daang Hari, Alabang. Screenshot
catalogue: intersections cut off / not continuing (BGC, signalized crossings),
junction kinks (Daang Hari), dangles; NOTE 13:2x-timestamped frames are
BUILD 8 (pre-fix) — only 17:2x/18:3x frames count against build 9 (their
summaries show "healed"). Desktop repro of BGC + Circulo Verde defects
PENDING (needs manifests/pins from owner). His 11 notes → issues #10-#16:
#10 gate-recompute hang (silent unchunked rerun, Rn forced) · #11 export
crash (in-memory zip, jetsam) · #12 CLEANUP EDITOR EPIC (raw review before
clean; manual connect/continue/rotunda-undo; links/unlinks w legend; GATES
MOVE TO CLEANUP STAGE; raw-vs-cleaned flick toggle; stepped analysis w
orphan checkpoints — SUPERSEDES v1 no-manual-editing) · #13 study rename +
NACH-threshold filter ("foreground network" feature) · #14 interop (QGIS/
depthmapX bundle naming, GPKG/DXF, cross-device bundle import) · #15 edge
effects lit + perf levers (2xRmax = Gil minimum; cost drivers = forced Rn +
unbounded Dijkstra) · #16 ML-assisted cleanup (corrections-as-training-data;
log schema first). Priority per owner pain: #10, #11 bugs first, then #12.
**CLEANUP REDESIGN ROUND 1 (862fc23, owner-approved, sim-verified)**:
CleanupPreset conservative (DEFAULT: dupes+induction+healing only) vs
simplified (old ruleset, opt-in). R5.2 induced T-junctions: 12 m radius,
30-deg bearing guard (aimed-at-target; <2 m exempt), level guard
(layer/bridge/tunnel), through-way split + weld, all logged. contract()
fixed: pre-existing self-loops (rings/loop ways) no longer eaten.
Scoreboard bbox dead-ends: raw 109 / b8 204 / b9 118 / conservative 104.
Alabang: 131 T-joins, 13 fragments rejoined. 17/17 tests (bridge +
parallel-wall negatives). App cards show T-joins. Spec R5.2+presets, PDF
regen. ss-cli --preset/--induce-r. All in build 10 batch.
**#10 #11 FIXED (1003f18, sim-verified)**: gate rerun now chunked w live
progress overlay (origins done/total %) + snackbar errors; bundle zip built
in background isolate (UI-thread compression triggered iOS watchdog kill on
big studies). Plus #17 library UX filed (first-run→pin, thumbnail grid 2/row,
list toggle, sort alpha/date). **CORPUS SURVEY done (owner directive):
docs/cleanup-corpus-survey.md** — headline: dual merge is a FACE problem
(neatnet/Thom/ESRI), COINS strokes = continuity backbone, cookie-cutter+
spider = kink-free consolidation, cluster-connectivity split kills false
merges. Cleaner redesign direction agreed in issue #9 comment. Ships as
build 10 AFTER owner review.

## 8. Issues index (github.com/leandrop0x/space-syntax-app)

#1 depthmapXcli rig (STAFF, not started — credibility gate) · #2 device
benchmarks (field data exists informally) · #3 WP1 engine (built; open until
rig validates) · #4 map UX (mostly done; segment-value labels remain) ·
#5 Overture/static extracts (phase 1 live; Overture unvalidated) ·
#6 stage-3 progress (Phase B) · #7 cleanup inspector (Phase C) · #8 export
suite (Phase D). ss-extracts repo has no issues; workflow live.

## 9. Not in scope yet / later

App Store public release (screenshots, listing, privacy labels); external
TestFlight group (1-day Apple review) when staff join; Android (parked);
GPKG/DXF writers for depthmapX hand-off (spec §10 TODO — matters for rig
reviewers); twin-merge calibration; light theme app-wide; urban-footprint Rn;
move repo out of Dropbox when dev gets heavy; Esri API key registration.

## 10. Working style with this owner

Plain language for tech, expert level for space syntax. He tests immediately
on real devices and reports precisely (screenshots). Present change summaries
before shipping (his explicit rule). He makes methods calls (2×Rmax rule,
radii-first UX, staged pipeline were his) — bring design decisions to him as
options with a recommendation. Milestones deserve celebration; he's building
toward showing the SS community and an Alabang gated-exclusion study
(gates on/off comparison — his likely first publication).

### BUILD 10 (1.0.0+10) — ARCHIVE CUT 2026-08-21 late, UPLOAD PENDING
Archive built and SHIP GATE PASSED (8/8 symbols, CFBundleVersion 10) at
app/build/ios/archive/Runner.xcarchive. Upload BLOCKED: Mac screen
locked/asleep -> GUI window creation hangs (Finder test hung too), so the
osascript Organizer route is unavailable; CLI xcodebuild -exportArchive
fails "No Accounts" / "No signing certificate iOS Distribution found"
(keychain holds only an Apple DEVELOPMENT identity; the distribution cert
is created on demand by the Xcode GUI, which needs the ASC session).
=> Owner must wake+unlock the Mac (password: owner-only category), then
either retry `xcodebuild -exportArchive ... /tmp/ExportUpload.plist` or
drive Organizer via osascript (works when session is unlocked).
DURABLE FIX (do this next): App Store Connect API key (.p8) + xcodebuild
-authenticationKeyPath/-authenticationKeyID/-authenticationKeyIssuerID —
removes the GUI/keychain dependency permanently. Owner action in the ASC
portal once.

### COMMUNITY-TOOLKIT SURVEY 2026-08-22 (owner asked "what else does the SS
### community use") — findings + spec corrections, issues #19-#23
URGENT FACTS: (1) **depthmapX resumed development** after 5 dormant years —
v0.9.0 (2026-07-27) and v0.9.1 (2026-08-09) CHANGED RESULTS (SalaScript sign
bug negated results on macOS/Linux; axial Integration [P-value] + RA [Penn]
fixed). Spec §0.2 now PINS v0.9.1; rig must record the tag. (2) **OpenMapping
validation was not executable as written** — no Total Depth column (so no
NACH), OS Meridian 2 source, PST engine, radii 2/10/100 km. §12.3.2 rewritten
as a weak plausibility check (Spearman CH/NC at R2000); depthmapXcli rig is
the real test. (3) **depthmapX computes neither NACH nor NAIN** (attribute
recipes only) → rig validates NC/TD/CH only; we export BOTH NAIN conventions.
(4) Peer-reviewed cover for our premise: Abdeldayem et al. 2026 EPB:UACS —
automated vs hand-refined models, integration robust (ρ .62-.87), **choice
fragile at R400 (ρ .51-.82)** → warn on NACH R400. (5) Pooled r vs observed
movement ≈ 0.5 (Sharmin & Kamruzzaman 2018) — never imply R² .8 is typical.
(6) Ecosystem moved: **spatialnous org** (salalib standalone, alcyon R pkg,
erodius Python, perdix = live QGIS fork ported to QGIS4); the official
esstoolkit is frozen (last push 2024-04) and JISCMAIL list closed 2024.
(7) Nothing comparable exists on mobile/web — the gap is real (Zhand/Simons/
Karimi SSS14 "Scaling-Up Space Syntax").
**OWNER CONFIRMED FOR ROADMAP: #20 (gate counts + best-fit-radius
correlation) and #22 (attraction reach/distance from OSM POIs).**
ORACLE RE-VERIFIED 2026-08-22 (owner asked): our depthmapX clone is commit
6ea9755 = "Bump version to 0.9.1"; segmtulip.cpp is BYTE-IDENTICAL v0.8.0..
v0.9.1, so every tulip/choice convention we mirror is unchanged across the
reawakening. v0.9.x changes are in genlib/pafmath.h (log2->pafLog2 feeding
dvalue/pvalue/entropy = AXIAL) + a NEW modules/segmentshortestpaths/ module
(reference implementation for #21's two-tap route). NACH/NAIN framing
corrected per owner: they are transformations of depthmapX's NC/TD/CH, so
the rig validates them TRANSITIVELY; only TD-vs-TD+2 is definitional.
ROADMAP FILED: #19 measures (Integration/Connectivity/MeanDepth free from our
traversal + segment-length weighting = the fix for the R400 choice fragility;
NAIN dual + choice log/rank) · #20 GATE COUNTS + best-fit-radius correlation
(the community's actual 10-step workflow, phone-native, nobody else has it —
protocol: ≥25 gates, 2.5/5 min, alternating-direction rounds) · #21 tap-to-
step-depth + 2-tap shortest path (most demo-able, near-free) · #22 attraction
reach/distance from OSM POIs (Place Syntax; growth edge; free input) · #23
interop (depthmapX-named CSV, QML styles, grade-separation fields for sDNA).
NOT recommended: axial maps, all-line, full urban VGA, agent analysis,
building interiors (historical, or need a different data model/compute).
Exception worth prototyping: **tap-to-isovist** (one point, one polygon,
Benedikt measures) — cheap and striking. Full report in the agent transcript;
key citations recorded in docs/methods-spec.md.

### BUILD 11 (1.0.0+11) — UPLOADED 2026-08-22 ("App upload complete:
### foreground 1.0.0 (11) uploaded")
Archive built, SHIP GATE 9/9 (ss_route added — export list + gate grep both
updated). Contents: everything in build 10 PLUS the cleanup editor
(link/extend/unlink/gate, corrections persisted+replayed+audit-logged),
original-vs-cleaned flick toggle, satellite+labels on cleanup views, and
route tracing / angular depth (spec §8.5, ss_route). 19/19 engine tests.
UPLOADED via osascript Organizer drive (session was
reachable again: Xcode window count 1, Distribute App -> Distribute clicked on
the 1.0.0 (11) row; progress sheet observed). NOTE screencapture still fails
("could not create image from display") even when GUI scripting works, so it
is NOT a reliable liveness probe — use `osascript ... count of windows`.
Previously blocked by the locked/asleep session: xcodebuild
-exportArchive fails "No Accounts / no iOS Distribution certificate" (the
distribution cert is created on demand by the Xcode GUI), and Xcode reports
0 windows so the osascript Organizer route cannot run either. screencapture
returns "could not create image from display" = no usable display session.
UPLOAD RECIPE THAT WORKS (use this, it is proven twice):
 1. `open <archive>.xcarchive`, then check `osascript -e 'tell application
    "System Events" to tell process "Xcode" to get count of windows'` — 1 or
    more means the session is live. DO NOT use screencapture as the probe: it
    returns "could not create image from display" even when GUI scripting
    works fine.
 2. Click AXButton "Distribute App" in window "Archives", then AXButton
    "Distribute" (defaults are correct: App Store Connect / upload).
 3. Poll `tell window "Archives" to tell sheet 1` and read `value of UI
    elements` — it goes "Uploading" -> "App upload complete: foreground
    1.0.0 (N) uploaded". Note nested osascript one-liners with `if ... return`
    inside a `tell` chain silently return empty; use the multi-line form.
DURABLE FIX (do first next session): App Store Connect API key (.p8) +
-authenticationKeyPath/-authenticationKeyID/-authenticationKeyIssuerID.
DOCS SHIPPED: docs/punchlist.md, docs/roadmap.md, docs/user-guide.md (+PDFs),
also copied to ~/Dropbox/LRP48GBMiniWorking/SpaceSyntaxApp Docs/.

### BUILD 12 (1.0.0+12) — ARCHIVE CUT 2026-08-22, UPLOAD PENDING
Adds the ATLAS PDF (issue #8) on top of build 11. Ship gate 9/9.
Upload blocked: after the owner's reboot the GUI session is not accepting
window creation (Xcode running, 0 windows, waited 5 min), and the CLI still
cannot sign for distribution — `security find-identity -p codesigning` shows
ONLY an "Apple Development" identity; no "Apple Distribution" cert exists in
the keychain, because Xcode's GUI creates/downloads it inside its own
session. So the Organizer route is the only one, and it needs an unlocked
desktop. Owner action: log in / unlock, then say go.
NOTE build 11 (already on TestFlight) contains everything EXCEPT the Atlas
PDF, so field testing is not blocked by this.

---

## 0b. ORACLE RIG — STATE AS OF 2026-08-23

**Built and working.** `tools/oracle-run.sh <extract.json> <lat> <lon> <study_m> [radius]`
runs this engine and depthmapXcli v0.9.1 on the SAME segment map and applies the
methods-spec §12.2 acceptance test. depthmapXcli lives at `~/.local/bin`
(macos_arm64, sha256 070ffa04c923508cd101ff349a56632b8bffc7a4d59ae5ac735cb9e5f48e4704).

### Current verdict, 40-segment lattice at Rn

| measure | result |
|---|---|
| NC | **PASS** — exact integer match, all segments |
| TD | **PASS** — max relative error 0.0 |
| CH | **FAIL** — max rel err 0.44, Spearman 0.946 |

### What is known about the CH divergence

depthmapX keeps ONE parent per node (`segmtulip.cpp:412`) and credits choice by
walking back from every leaf with a `choicecovered` flag: a shortest-path TREE,
where a tie gives one route the whole journey. `analyze.rs` uses Brandes with
sigma path counts and splits credit between tied routes. Hence ours are
fractional (121.0, 124.25) and depthmapX's are integers (84, 87).

Choice accumulates across roots in salalib and is written by a SECOND loop over
`cursor` (line 672), summing `audittrail[cursor][r][0].choice + [1].choice`.
Counting each node once along the leaf walks is equivalent to "number of reached
nodes strictly below this one in the tree".

### 2026-08-23 later: the gate PASSES on a tree

`tools/fixtures-tee.json` (a spine with two stubs, five straight segments, no
cycles) is **ACCEPTED** — NC, TD and CH all exact. The lattices, which have
cycles, still fail CH at Spearman ~0.987.

That localises the whole remaining problem: **where there is only one route
between two streets we match depthmapX exactly. The difference is entirely in
which route is credited when alternatives exist.** Totals are conserved (9680 vs
9640 on the irregular lattice, 0.4%), and 22 of 60 segments already agree.

### THE FINDING: our finite-radius semantics are wrong (2026-08-23)

On the real Alabang network (14,656 segments, both sides identical after
`--straight`):

| radius | NC | TD | CH |
|---|---|---|---|
| **Rn** | **PASS** exact | **PASS** exact (Spearman 1.000000000) | fail, ~1.60x |
| R1200 | fail | fail | fail, ~1.27x |

Rn passes and R1200 does not, which localises it to the radius.

**depthmapX applies the radius to the whole ROUTE; we apply it to the
DESTINATION.** salalib carries a per-radius coverage bitmask through the
traversal (`uncovered[ref][dir] & coverage`, `(coverage >> rbin) << rbin`), so a
route that exceeds radius r stops contributing to that radius entirely. It
therefore computes, per radius, the least-turning route *among routes that stay
within r*. We compute one unrestricted least-turning route and then discard
destinations whose distance exceeds r.

Those differ whenever a street is reachable within r by a turnier route while
the globally-straightest route to it is longer than r. depthmapX counts it; we
throw it away.

**Confirmed directionally, not just inferred:** at R1200 our node count is LOWER
for 13,390 segments and HIGHER for ZERO. Mean 883 against 966 -- we miss about
9% of reachable streets.

**This affects every finite radius the app reports** -- R400 through R2000, and
therefore NAIN and NACH at those radii, which is most of what anyone looks at.
Rn is unaffected.

The fix is a per-radius constrained traversal (salalib's coverage mask, or
equivalently one pass per radius with a metric cap on the path, not just the
endpoint). It is a real piece of work and it will change every finite-radius
number the app has produced.

### Earlier real-network run (before segment definitions were reconciled)

Numbers, with both sides on chord geometry (`ss-cli --straight`):

| measure | result on 4,987 matched real segments |
|---|---|
| TD | Spearman **0.999969**, max rel err 3.2% |
| CH | Spearman **0.963** |
| NC | fails: ours counts 5,137 segments, depthmapX 5,000 |

**Do not read those as validation.** The comparison is polluted, and the
pollution is now fully explained. Flattening our polylines to chords destroys
information that the real network carries:

- **105 endpoint-pairs are shared by two segments each** — streets that bow
  apart in reality become coincident lines once flattened, and depthmapX dedupes
  them.
- **30 segments are closed loops** — a loop flattened to its chord has zero
  length and vanishes.

5137 − 105 − 30 = 5002 against depthmapX's 5000. The gap is accounted for.

**So `--straight` is the wrong way to compare on real data.** The right way is
the opposite: adopt depthmapX's own segment definition for the rig run by
SPLITTING our polylines at every bend, so both sides hold identical straight
segments and identical topology. That needs `segment::build` to split at every
vertex rather than at degree != 2 (spec R7.1), and the interstitial-node merge
disabled, both under the rig flag only. Until then, exact real-world validation
is not available — only the straight synthetic fixtures are conclusive.

### Three hypotheses tested and REJECTED (do not repeat)

1. **Per-direction trees** — tracking each segment once per direction of
   approach and summing: Spearman fell to 0.935 and magnitudes inflated ~2.6x.
   Counting over SEGMENTS is right.
2. **Insertion-order tie-breaking** — adding a sequence number so full ties are
   settled oldest-first, matching `insert_sorted` + `back()`: *no change at all*.
3. **Far-end vs centre distance for queue order** — salalib carries
   `metricdepth` to a segment's far end (`+ seglength`) while testing radius at
   its centre (`+ seglength * 0.5`). Implemented both separately: *no change at
   all* on these fixtures (all-90-degree turns, equal steps). Kept anyway, as it
   is faithful to the source and will matter where turns are not right angles.

That two tie-break changes moved nothing is itself evidence: **the residue is
probably not tie-breaking**. Suspect instead the angular quantisation, which
provably differs at some angles — ours is `floor((theta/90) * 256.5) / 256`,
salalib's is `floor(angle_units * bins * 0.5)`. At 90 degrees both give 256, so
every fixture built so far cannot see the difference. **Next step: a fixture with
non-right-angle junctions**, which would expose it if it is real.

### Two earlier attempts that did NOT work

1. Single-parent tree + subtree counting, crediting both states of a segment:
   integers, but ~2.6x too large; Spearman fell to 0.865.
2. As above but crediting only the segment's best approach: Spearman 0.869.

Both are WORSE than the current Brandes code (0.946), so `analyze.rs` was left
as it is. The counting rule is right; what does not yet match is the TREE — that
is, salalib's traversal order and direction semantics.

### What the fix actually requires

A faithful port of salalib's traversal, not a patch to the accumulation:
- bucketed bins indexed by tulip bin (`bins[currentbin]`), popped from the BACK
  (`bins[currentbin].back()`), so ties resolve by `SegmentData` ordering, not by
  our binary heap's ordering;
- salalib's direction semantics (`dir = (lineindex.dir == 1) ? 0 : 1`, root
  seeded with dir 0 meaning "both ways");
- the per-radius `coverage`/`uncovered` bitmask that decides which nodes a given
  radius reaches, rather than filtering afterwards on metric distance.

Fixing this changes every CH and therefore every NACH the app has produced.
Owner approved that consequence on 2026-08-23 ("we need to align w the oracle").
