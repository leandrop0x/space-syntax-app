# Build 44 change summary — for your approval

For your review before anything is cut or uploaded. This does not authorise a
build: it is the plain-language account the standing rule asks for first.
**8 October 2026**, written after round 43's steps A, A2, 1, 2 and 2b, each
reviewed and accepted by the architect (`docs/round43-brief.md`). Build 43 is
already out on iPhone/iPad and Mac; this summary covers what is new since it,
and — because **Android has not had a build since 37** — what Android users get
in one jump. Every number below comes from those reviews and reports
(`docs/round43-stepA.md`, `-step1.md`, `-step2.md`, `-step2b.md`).

**Nothing of build 44 has been built or run on a device yet.** It was tested on
the Mac mini: the engine's tests (88 + 13, on both Mac slices), the app's test
suite (338 passing, 7 skipped, three runs of three), and byte-for-byte
comparisons against `main`'s engine. Android's build 43 was built and started on
an emulator (see section 6), but not past the sample studies.

---

## 1. Your rulings this build carries

- **No foreground pages without the slider.** The atlas no longer prints a
  built-in "foreground" at NACH 1.35 — you said 1.35 is not a standard value.
  With the results screen's *Foreground network* filter **off**, the atlas has
  **no foreground pages**. With it **on**, the atlas prints exactly what the
  slider shows (section 4).
- **">=" in the atlas.** The atlas PDF cannot draw "≥" (its built-in font lacks
  the character, and has not been able to since August); it now writes ">=". The
  screen keeps "≥".
- **Android ships as build 44, with iPhone/iPad and Mac**, signed with the **new
  upload key** you made on 8 October (the old one, exposed in September, is
  retired and kept in `~/keys/retired-20261008`).
- **The privacy policy is published** at
  `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`
  (commit `3dcb02a`), on your yes. It covers Android, iPhone/iPad and Mac, and
  names the four public map servers the app uses.

## 2. Small fixes on every platform

1. **A study under a kilometre no longer reads "0 km".** The Library card now
   says "500 m", "800 m", "1.2 km".
2. **The pin screen's size estimate knows the motorway switch.** With *Leave out
   motorways, expressways, tollways* on, the estimate counts only the streets the
   engine will keep. (Only when the map is already on your device; with no map yet
   it is still the density guess, which cannot be subtracted from.) The app's rule
   and the engine's rule are tested against the same list of 20 tag combinations,
   so they cannot drift apart.
3. **The cleanup report names what the switch left out.** With the switch on, the
   *Network cleanup* sheet gains: how many km were left out, the ten largest roads
   by name, and one line for the km on ways that carry no name or ref. Measured:
   Barcelona 17.9 km (Ronda Litoral 12.9 km first); Singapore 719.5 km (Pan-Island
   Expressway 87.2 km first; 211 km on unnamed ways, which is why they are one line
   and not ranked). With the switch off, the report is unchanged.
4. **A street with no NAIN value is drawn in neutral grey**, not in the lowest
   colour. You ruled in round 41 that a street reaching nothing at a radius has
   *no* value; it used to look "least integrated" on the map. Now it is grey on
   the screen map, in the printed atlas and in picture exports, and the legend
   gains a grey **"no value"** row with its count — only when there are any. The
   seven classes and their ranges are unchanged. (NAIN only; other measures keep
   their colours.)
5. **The cleanup markers come out in the same order every run.** Same markers as
   before, now written in a fixed order, so two runs of one study give the same
   file. Nothing is drawn differently.
6. **Right words per device.** The "high crash risk" note used to say "iOS will
   probably stop the run" on any phone; it now names the device's own system
   (Android says Android). The "location not allowed" message gives each
   device's own Settings path (iPhone unchanged; Android: *Settings > Apps >
   SpaceSyntaxApp > Permissions > Location*; Mac: *System Settings > Privacy &
   Security > Location Services*). The cleanup sheet's footer about where the bundle
   is saved is likewise per device (iPhone unchanged; Android says it is in the
   app's private storage and to use Share; Mac gives the folder).

## 3. Proved unchanged

With the motorway switch off, against a fresh build of `main`'s engine, on
Singapore and Barcelona (vehicular, with relation squares) and Venice and Barcelona
(walkable): every output file is **byte-identical** — results, GeoJSON, DXF,
summary and the manifest that carries the cleaning report. The cleaning log is
equal once sorted (its row order was already different on every run, in `main`
too; not changed). The cleanup markers are the same set, now in a fixed order. With
the switch on, only the manifest differs, by the new report fields. The analysis
code (`analyze.rs`) is untouched.

## 4. The atlas's foreground follows the slider

- **Filter on:** the atlas uses the slider's **measure, value and "at every
  radius" choice** — the same rule the screen uses, so screen and print cannot
  disagree (tested street for street against the old screen filter, on four
  measures, six values and every radius). If "at every radius" is on, there is one
  page per radius showing the streets that clear the value at every radius; if
  off, one page per radius for the streets that clear it *at that radius*, plus a
  final "at EVERY radius" page. Page titles, the cover, the on-page box and the
  footer name the measure, the value and the rule. The atlas sheet says so before
  you build: *"Foreground: NACH ≥ 1.42 at every radius - from your slider"* (the sheet is on screen, so it keeps "≥"; the printed pages say ">=").
- **Filter off:** no foreground pages. The atlas sheet says: *"Switch on the
  Foreground filter on the results screen to add foreground pages."*
- **A new "Foreground only" switch** (available only with the filter on): the
  cover, the two cleaning pages and the foreground pages, without the map for each
  measure and radius. The sheet's page count and size estimate follow it. This is
  your "reduce the atlas compilation".

## 5. Round 43 on Android — what Android users get

Android's last build was **37 (29 August)**. Build 44 is the catch-up, and the
first Android build the Play Store would carry. In one jump, Android gains
everything built since:

- **A first-run tutorial** (build 41): with the phone's location, a small walkable
  study of the streets around you; if location is refused, two sample studies
  (Intramuros, Ciutat Vella) that need no network and no location.
- **The corrected NAIN** (build 41): NAIN = (NC + 2)^1.2 / TD. **Android's NAIN
  values will differ from build 37's** — this is a change of formula, not a
  fault, and the release notes say so.
- **Walkable studies and whole-region studies** (builds 40–41): squares, footways
  and paths; radii up to 2 km; a region as one study.
- **Leave out motorways, expressways, tollways** (build 43), and **much faster
  large walkable studies** (build 43; the Paris region went from 48 to 4 minutes on
  the Mac mini — a phone is slower and has not been measured).
- **A legend with values, wide layouts on tablets, search inside your downloaded
  maps** (build 41), the walkable-copy fix (42), and this build's items above.
- **What Android does not have, on purpose:** Apple Maps search, iCloud sync of
  study setups, and the Mac's update notice. On Android only the map and imagery
  requests leave the phone (the privacy policy and the Play "Data safety" answers
  say exactly this).
- **Android-only fixes in this build:** the "iOS will stop the run" wording, the
  iPhone Settings path in the location message and the Files path in the cleanup
  footer (section 2, item 6); the Library "0 km" (all platforms).
- **Signing and Play:** the Android bundle is signed with the new upload key;
  Play Console registration, the listing text, the Data-safety and App-content
  answers and the release notes are prepared in `docs/play/` (refreshed 8 October).
  Nothing has been uploaded.

## 6. Not yet checked

- **The Android emulator checks.** Done: the app starts, the first-run screen
  shows, a refused location falls back to the samples, and Intramuros installs and
  draws. **Not done:** the tutorial with a set location, a region study, and the
  motorway switch — the emulator was starved when the Mac was busy (Android
  reported "not responding" for the system and the app) and was stopped; they wait
  for a quiet Mac.
- **New Play screenshots.** The four in `docs/play/screenshots/android-*.png` were
  taken before the "0 km" fix and the iPhone-path fix, and none shows a coloured
  results map — to be retaken, with one results map added.
- **Seen on a device:** the **grey no-value streets** (screen, printed atlas,
  picture export) and the **atlas foreground pages** (sheet, the greyed "Foreground
  only", titles, ">="). All are tested in code, and the picture export and the PDF
  page lists are drawn and counted in tests, but no printed page or phone screen
  has been looked at.
- **Phone timing** of whole-region studies (all speed figures are the Mac mini's).
- One intermittent test failure, cause unknown: 2 of 11 full app-suite runs in
  step 1 ended badly — the coder's first run (an end-to-end motorway test) and the
  architect's first run (study_run_test, 'stop, list as interrupted, continue
  regrouped'), each a test that starts the real engine, both while the Mac was
  busy. Neither repeated: the next 21 full runs passed (step 1: 5 + 2, then a
  fresh first run on main and on the branch; steps 2 and 2b: 3 + 3 each, coder and
  architect).

## 7. What build 44 will need

- **The version.** `pubspec.yaml` still reads `1.0.0+43`; it is **not** bumped in
  this step. Build 44 needs it set to `1.0.0+44` **at build time, with your yes**
  (Android's version code is the same number, and Play needs it to go up).
- **Rebuilt engine libraries** for iOS, Mac and Android (the engine changed:
  marks order, the report, the no-value rule's data), then the full test gate on
  the built libraries.
- **The Android bundle**, built with `tools/build-android.sh play` (Gradle with
  its daemon off, at background priority), checked for the new key's certificate —
  not the retired one.
- **A device look** at the items in section 6, and the Mac app launch-check by the
  architect before any upload, as always.
- **Your approval of this summary.** Uploading to TestFlight, publishing the Mac
  download and its update notice, and anything in Play Console are each a separate
  yes.
