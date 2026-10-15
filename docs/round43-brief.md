# Round 43 — brief

**Written for the coding session that implements it.** Build 43 shipped on 2
October (TestFlight 43 VALID; Mac `mac-43` published). Round 42's record:
`docs/round42-brief.md`. Target: build 44. No build is cut without a change
summary and the owner's approval.

**Rules that do not bend:**
- **Hand off at the end of each round or build, before any pause longer than
  a day, or at 90% of the context window — whichever comes first** (owner,
  15 Oct; 90% only since 8 Oct) — every window; `docs/handover-prompts.md`.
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

## Step A — Android catch-up (DO THIS FIRST, before steps 1 and 2)

**Owner, 8 Oct:** start Android with the coder; the privacy policy is to live
on the public `ss-extracts` repo. Android has been on build 37 since 29 Aug;
nothing Android has shipped. The toolchain is on this mini (JDK 17, SDK,
NDK, `cargo-ndk`, the three Rust Android targets — HANDOFF, 18 Sep) and
`tools/build-android.sh` builds the engine per ABI and gates the result.
**The old upload key (`~/keys/spacesyntaxapp-upload.jks`) is exposed** — its
password was printed in a coder session in September — and it never signed a
Play upload: it must be retired, never used. The 29 Aug bundle in
`../SpaceSyntaxApp Play/app-release.aab` is signed with it: never upload it.

**Do:**
1. **Bring Android to build 43:** `taskpolicy -b tools/build-android.sh`
   (arm64 APK; with no new key the release falls back to debug signing — fine
   for testing). Its gates must pass: INTERNET present, nine engine symbols
   per ABI.
2. **Check it on an emulator, headless** (`-no-window`; nothing appears on
   the owner's screen; never his own devices), at background priority. If the
   emulator is unusably slow at background priority, stop and report — do
   not raise its priority (PlaceWright). Check: it launches; the tutorial
   with location refused falls back to the samples, and with an emulator
   location set (`adb emu geo fix`) runs a small walkable study; the samples
   install; no Apple search section, no iCloud, no Mac update check; a region
   study and the motorway switch behave as on iOS. Anything Android-only that
   breaks: stop and report it before fixing.
3. **The key rotation, ready for the owner — not done by you:** make sure
   `tools/make-android-key.sh --rotate` retires the old keystore (renamed
   with the date, kept, never deleted) and creates a new one whose password
   the **owner types** at keytool's prompt. Never print or read a secret's
   value (check field names, never values); never run the creation yourself.
   Give the owner the exact command in your report.
4. **Refresh the Play materials** in `docs/play/`: the listing text for what
   is new since build 37; the Data-safety and App-content answers (location
   for the tutorial; on Android nothing leaves the device but the map and
   imagery requests — no Apple search, no iCloud, no update check); new
   screenshots from the emulator, padded (never cropped) to Play's 9:16.
5. **The privacy policy for the public repo:** bring
   `docs/play/privacy-policy.md` up to date for every platform, and prepare
   `privacy-policy.md` (plus a one-line link in its README) for
   `leandrop0x/ss-extracts` in a local clone. **Do not push it** — put the
   exact text in your report; the architect reviews it and the owner says yes
   first. Its address will be
   `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`.
6. **Not in this step:** the Play bundle (after the owner has made the new
   key), anything in Play Console, any upload or publication.

Report in `docs/round43-stepA.md`, commit, push `round43`, stop.

---

## OWNER, 8 Oct — the step-A test APK may carry the old key

The brief's "falls back to debug signing" was wrong: `~/keys/spacesyntaxapp/key.properties`
still names the old keystore and it resolves on this Mac, so every release build
signs with the exposed key until the rotation. The owner's ruling: **yes, the test
APK may be signed with it — emulator only, never copied off this Mac.**

## Review — step A (architect, 8 Oct, `round43` at `dbce7e3`) — PARTLY ACCEPTED

Checked on the exact files, not from the report.

**Accepted:**
- **The Android build 43.** Re-checked on the APK the coder built (app/ and core/
  at `dbce7e3` are identical to `main`): the *packaged* `libss_ffi.so` exports
  9/9 entry points (Gradle strips the packaged copy, so count with `llvm-nm -D`;
  without `-D` it reads "no symbols" — a yardstick trap, not a fault);
  permissions INTERNET, fine and coarse location only; versionCode 43,
  targetSdk 36; signer = the old key, certificate SHA-256 `000af073…6b3e`, as
  the coder reported.
- **`tools/make-android-key.sh`.** The owner types the password (hidden, twice,
  zsh `read -s`); it reaches keytool through the environment
  (`-storepass:env`), never the command line; nothing prints it; `--rotate`
  moves the old keystore and its properties file to `~/keys/retired-<date>`
  (a second retirement the same day gets its own folder), never deleted.
  One small fix: it retires the old key *before* asking for the password, so a
  mistyped pair leaves no key until a re-run — ask first, then retire.
- **Play listing, release notes, Data-safety and App-content answers.**
  Location declared collected (approximate and precise), not shared, app
  functionality, processed ephemerally, not linked to identity — the cautious
  and true declaration; every endpoint in the code is HTTPS.
- **The privacy policy** — true to the code for every platform: GitHub extracts,
  Esri imagery (`server.arcgisonline.com`), Apple search only on Apple platforms
  (`apple_search.dart:32`), iCloud only on Apple platforms (`cloud_sync.dart:157`),
  the update check only on the Mac (`mac_update.dart:169`); no analytics, fonts
  or crash-reporting packages. The `ss-extracts` clone holds the same text plus
  a one-line README link, uncommitted, nothing pushed.

**To fix (step A2, docs and one script):**
1. The policy omits the app's **first** Overpass server, `overpass-api.de`
   (`overpass.dart:11`); name all four (also in the clone).
2. `listing.md`'s "Note on hosting the privacy policy" still lists options — the
   owner chose `ss-extracts`; say so.
3. The key script: ask for the password before retiring the old key.

**Not done — owed before the Play bundle:**
- **The emulator checks** stopped at the samples (launch, location-refused
  fallback, Intramuros installs and draws). Not run: the tutorial with a set
  location, a region study, the motorway switch. Android reported "not
  responding" for System UI and the app at load 37 — a starved emulator most
  likely, unproven. Re-run when the Mac is quiet, still at background priority.
- **Screenshots:** sizes right (1350 × 2400, padded, not cropped), but two show
  bugs — the Library card reads "0 km" and the location-refused screen gives the
  iPhone settings path. Retake after step 1, and add one coloured results map.

**Added to step 1 (found in step A; app code, so not in step A):**
- 5. A study under 1 km reads "0 km" on its card on **every platform**
  (`studies_screen.dart:1129`, integer kilometres) — use `areaWords`.
- 6. `device_budget.dart:260` tells an Android phone "iOS will probably stop the
  run"; `location.dart:20` gives the iPhone settings path on Android.
- 7. Add `app/android/.kotlin/` (the Kotlin compiler's session folder, left by
  every Android build) to `.gitignore`.

**Process notes:** the coder's Gradle and Kotlin daemons were still alive after
the report said they were stopped (idle, background priority, 1.4 GB) — the
architect stopped them. Every later Android build runs with
`GRADLE_OPTS="-Dorg.gradle.daemon=false"` and checks for daemons afterwards.
The architect's watch flags `build-android.sh` (the relaxed flag added in
`33e667b` was refused by the session's safety check and is unused); three alarms
this step were false (a Kotlin session folder, and the word in two documents).

## Review — step A2 (architect, 8 Oct, `round43` at `b6c0c89`) — ACCEPTED

All three fixes as asked. The policy names the four Overpass servers in the
app's order (`overpass.dart:11-14`); the `ss-extracts` clone holds the identical
file plus the README line, uncommitted, nothing pushed. `listing.md` states the
hosting decision. The key script asks for the password (twice, matched, length)
before it retires anything — a mistyped pair now changes nothing; `zsh -n`
clean. `main` pushed at `13f98c2`. Waiting on the owner: his yes to publish the
policy; the rotation, which he runs himself; the emulator checks at a quiet time.

## OWNER, 8 Oct — the key, the policy, and build 44 on every platform

- **The key rotation is done** (09:46, by the owner in his own terminal): the old
  keystore and its properties file are in `~/keys/retired-20261008`, kept; the
  new keystore and `key.properties` are in place and point at each other.
  The owner backs up both new files off this Mac.
- **The privacy policy is published** on his yes: `ss-extracts` `3dcb02a`
  (policy + one README line); the live file at
  `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`
  matches the reviewed text byte for byte (checked from outside).
- **Android ships as build 44, with iPhone and Mac** — the first Play bundle
  carries round 43 (step 1's Android words and the "0 km" fix), signed with the
  new key. The architect tells the owner when the bundle is verified and ready,
  then walks him through Play Console registration (check first: personal or
  organization developer account — a personal account made after Nov 2023
  needs a 12-tester, 14-day closed test before production; internal testing
  works at once).
- Still open: when the emulator checks may run (a quiet Mac).

## Review — step 1 (architect, 8 Oct, `round43` at `67486e6`) — ACCEPTED

Re-run in a separate checkout of `67486e6` at background priority, against a
fresh build of `main`'s engine (`git archive main core`).

- **Proofs (architect's own), switch off, study 1200 m, radii 400/800:**
  Singapore and Barcelona vehicular, Venice and Barcelona walkable — every
  output file except the marks and the log byte-identical to `main` (7 files
  each, none added); `cleaning_marks.json` **byte-identical between two branch
  runs** and equal to `main`'s as a set (order-free canonical hash); sorted
  cleaning logs equal. **Switch on** (Singapore vehicular): only `manifest.json`
  differs, by exactly three added keys (`motorways_excluded_len_m`, `_top`,
  `_unnamed_len_m`), no value changed. 719.5 km left out, Pan-Island Expressway
  first (87.2 km), unnamed 211.1 km — the whole-island extract: the figure
  counts the downloaded map, as "Private network excluded" beside it does.
- **Code:** `left_out_by_motorway_switch` counts only ways the switch alone
  removed (classified twice, with and without it), so the network is
  untouched; ties broken by name; the Dart `isMotorwayLike` is the engine's
  rule line for line, and one shared list of 20 tag cases runs through both.
- **Gate:** `cargo test` 88 + 13 native and x86_64; `flutter analyze` clean;
  app suite runs 2 and 3: 318 passed, 7 skipped. **Run 1 ended without a
  verdict**, its last line in `study_run_test.dart` ("stop, list as interrupted,
  continue regrouped"). A first run in fresh checkouts then passed on both
  sides (`main` 285, branch 318).
- **Open — an intermittent app-suite failure:** 2 of 11 full runs (the coder's
  first, the architect's first), each in a different test that starts the real
  engine, both under load; not reproduced since; not shown to come from this
  step. Step 2's gate keeps full logs (`-r expanded`) so a repeat names its
  message.
- **Not seen by eye:** the grey no-value streets on a device and in a printed
  atlas (tests only) — part of the emulator pass and the owner's device check.
- Two idle Gradle/Kotlin daemons at normal priority since 09:00, claimed by no
  window, were stopped by the architect (10:25).

## Review — step 2 (architect, 8 Oct, `round43` at `318c62f`) — ACCEPTED, step 2b to follow

- **Gate re-run** in a fresh checkout of `318c62f`, background priority:
  `flutter analyze` clean; app suite 333 passed, 7 skipped, **three of three**
  (the first in the fresh checkout included; full logs kept) — no repeat of
  step 1's intermittent failure. `core/`, `app/android|ios|macos` unchanged
  since `67486e6` (the watch's frozen paths).
- **Code:** the screen filter's rule moved verbatim into `foregroundClears`
  (`atlas_pdf.dart:292`) and both the screen and the atlas call it — screen
  and print cannot disagree. Filter on: the atlas prints the slider's measure,
  value and rule; sheet, cover, titles and footer say so.
- **`REPRODUCE.txt` left unchanged — accepted:** it travels in the study
  bundle (`export_share.dart:255`), not with the atlas; the atlas states its
  own rule.
- **Confirmed, pre-existing since 28 Aug: the atlas cannot print "≥".** It
  uses the PDF's built-in Helvetica, which lacks the glyph; a one-line PDF in
  that font renders "NACH ☐ 1.35" (checked by eye), ">=" renders.

## OWNER, 8 Oct — the atlas's foreground

- **"≥" becomes ">=" in the atlas** (the screen keeps "≥").
- **"1.35 is not a standard foreground value"** — the slider's value is what
  prints. With the filter off: asked whether the atlas then prints no
  foreground pages (architect's recommendation) or the slider's starting point
  (75% of the measure's range). **Owner: "yes correct" — with the filter off
  the atlas prints no foreground pages; 1.35 is gone.** → step 2b.

## Review — step 2b (architect, 8 Oct, `round43` at `14be0e8`) — ACCEPTED

Fresh checkout of `14be0e8`, background priority: `flutter analyze` clean; app
suite 338 passed, 7 skipped, three of three (full logs kept). No 1.35 left in
`app/lib` (only unrelated line heights); `foregroundNachThreshold` gone. With
the filter off the atlas has no foreground pages and "Foreground only" is
greyed with the owner's line; with it on, step 2's pages and sets unchanged.
The PDF writes ">=" (`ForegroundSetting.pdfRule`); "≥" remains only in the
on-screen `rule` and comments. The font-warning guard builds every page kind,
fails on any "Unable to find a font" line, and proves itself with a companion
test that draws "≥" and must see the warning.

**Round 43's code is complete** (steps A, A2, 1, 2, 2b). Owed before build 44:
the emulator checks and new Play screenshots (waiting for a quiet Mac — the
PlaceWright architect window, session 86, was asked to say when), then the
build-44 change summary and the owner's approval.

## OWNER, 8 Oct evening — build 44 on hold until the weekend

The build-44 change summary (`a721dde`, reviewed, one correction) went to the
owner; he holds the build until Sunday 11 October. Nothing is merged or built
before his yes. **The emulator checks are on hold too** (owner, same evening) —
nothing Android runs before the weekend.

## OWNER, 15 Oct — BUILD 44 APPROVED; new windows

"Yes" to going ahead with build 44 now, on `docs/build-44-change-summary.md`
(`round43` `a721dde`): merge, `1.0.0+44`, iOS, Mac (notarized as in 43) and
Android (Play bundle with the new key, plus a test APK), all at background
priority, nothing uploaded — TestFlight, `mac-44` and Play each need their own
yes. Also "yes" to the new handoff rule (end of round or build, before a long
pause, or 90%). Fresh windows take over: "SS Architect 44" (Opus 5.5) and
"SS Builder 44" (Sonnet 5.5); the plan is in the handoff doc's top box.

## Build 44 — verified by the architect, 15 Oct

`main` `4108c6e` (merge `b341e65`, version `d916a1d` 1.0.0+44; `analyze.rs` 0
lines against build 43). Every sha256 matches `docs/build-44-record.md`.
**IPA** 28,329,907 bytes `275a40d9…2eee`: build 44, 9 engine exports, Apple
Distribution with the App Store profile, get-task-allow false, app code
compiled 15 Oct 11:17; "no value" legend and motorway-switch wording present
(the Android and Mac Settings paths are absent, which looks like compile-time
removal of other-platform code; the iOS path is unchanged). **DMG** `SpaceSyntaxApp-44.dmg` 30,362,166 bytes
`f2e20681…6c5d`: build 44, notarized and stapled (DMG and app), engine
`x86_64 arm64` with 9 exports each; launched from the read-only mount 20 s,
announced, still running at 20 s, gone after quit, no crash report (the
first attempt's 20 s process check came back empty; the second was sampled at 2/5/10/20 s
and stayed up). **AAB** 68,006,729 bytes `661050ec…fc0b` and **test APK**
70,214,752 bytes `23e54b20…78c5`: versionCode 44, signer SHA-256
`94f10111…c497` (the new 8 Oct key, not `000af073…`), permissions INTERNET +
fine/coarse location (plus androidx's app-private receiver permission and
ProfileInstallReceiver's DUMP guard, neither user-facing), 9 exports in each
of arm64-v8a, armeabi-v7a, x86_64. Uploads await the owner, one by one.

**BUILD 44 SHIPPED (Mac + TestFlight), 15 Oct — done from the architect window on the owner's
direct instruction** ("Do the Mac publish and TestFlight upload yourself from this window"),
after the builder rightly declined an approval relayed from another window. `mac-44`
published and marked Latest; the public DMG fetched back is byte-identical to the verified,
launch-checked file (`f2e20681…6c5d`, 30,362,166 bytes); `mac-latest.json` → 44 with that
hash; `mac-43` and older untouched. TestFlight: altool "UPLOAD SUCCEEDED" for the verified
IPA as is (`275a40d9…2eee`, unchanged after). Play: nothing yet — awaits the owner.

**Build 44 on Play internal testing, 15 Oct** (owner's yes in this window). App created in the
personal account ("PlaceWright", 8694082833866576215): SpaceSyntaxApp, package
`dev.leandrop0x.foreground`, App, Free, both declarations accepted; Play App Signing on
by default, "automatic protection" left on. The verified AAB (`661050ec…`, hash re-checked
just before) uploaded by the owner's drag (browser tools can't upload 68 MB); Play read it as
44 (1.0.0), target SDK 36, 3 ABIs, 15 MB install. Internal track ACTIVE; tester list
"SpaceSyntaxApp owner" (1). Join link: https://play.google.com/apps/internaltest/4701161408859456911.
Personal account: production needs a 12-tester, 14-day closed test first. Still to do: store
listing, App content, Data safety (answers in `docs/play/listing.md`), then the closed test.

**Play listing and App content, 15 Oct** (owner: "fill in … from docs/play/listing.md").
Default store listing saved: name, short and full description (listing.md, unwrapped),
512 icon, feature graphic, the four android-*.png screenshots. Store settings: Maps &
Navigation; contact email published. App content, 9 of 10 done: privacy policy (ss-extracts
URL, live 200), no ads, no sign-in needed, advertising ID no, government no, financial none,
health none, audience 18+, Data safety = approximate + precise location, collected, not
shared, ephemeral, optional, App functionality; encrypted in transit; no accounts; deletion
"no, data deleted automatically" (it is never retained). OPEN for the owner: content rating
(needs his yes to IARC's Terms of Use), the AI-asset label question, sending the changes
for review.
Content rating done on the owner's yes to IARC's terms (all "no", All Other App Types):
ESRB Everyone, PEGI 3, USK all ages, ClassInd all ages, Google Play 3+. App content: all
caught up. Dashboard setup complete; next is the closed test (countries, testers, release,
send to Google for review) — owner decisions.
**Closed test submitted, 15 Oct** (owner: all countries, lists "Consilio + Core" (16) and
"external testers" (20), build 44, send for review). Closed testing - Alpha: 177 countries +
rest of world, release 44 (1.0.0) with the same notes; 14 changes sent to Google for review
("typically within 7 days"). Internal link https://play.google.com/apps/internaltest/4701161408859456911;
closed opt-in link (live after approval) https://play.google.com/apps/testing/dev.leandrop0x.foreground.
Next: on approval, testers opt in; 14 days after 12 opt-ins, apply for production.
**Closed test APPROVED, 15 Oct** — Closed testing - Alpha: 44 (1.0.0) "Available to selected
testers", released 15 Oct 2:34 PM, 178 countries/regions. 3 testers opted in at the
architect's check. Opt-in: https://play.google.com/apps/testing/dev.leandrop0x.foreground
(Android: https://play.google.com/store/apps/details?id=dev.leandrop0x.foreground). Next:
12+ opted in for 14 consecutive days, then apply for production — the depthmapX/UCL
clearance (memory: project-launch-roadmap) must be settled before that.
