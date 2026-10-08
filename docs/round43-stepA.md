# Round 43 — step A: the Android catch-up (report)

Coder window, 8 October 2026. Branch `round43`, worktree `~/dev/ssa-round43`.
Nothing was uploaded, published or pushed to `ss-extracts`; no Play Console
action; `analyze.rs` and `pubspec.yaml` untouched; nothing under `~/keys`
read or touched. Every heavy command ran under `taskpolicy -b`.

## Verdict in one paragraph

Build 43 **builds for Android and passes its gates**. On a headless emulator it
**launches, shows the first-run screen, and — with location refused — falls
back to the two samples, and a sample installs and draws.** The rest of the
emulator checklist (tutorial with an emulator location, a region study, the
motorway switch) is **NOT done**: at background priority the emulator became
unusable (Android's own System UI and then the app were declared "not
responding" while the Mac was at load average 37), and the brief says to stop
and report rather than raise its priority. I did not. The key rotation is
ready, the Play materials are refreshed, the privacy policy is prepared
(unpushed).

## 1. Build 43 on Android

`taskpolicy -b tools/build-android.sh` (arm64 release APK, `1.0.0+43`).
- Engine gate: **`gate arm64-v8a: 9/9`** engine symbols.
- INTERNET permission present (aapt2). `libss_ffi.so` packaged (1,248,296 B).
- APK 65 MB, `app/build/app/outputs/flutter-apk/app-release.apk`
  (SHA-256 starts `1bb85a9f0c384032`).
- **Signer** (`apksigner verify --print-certs`): CN=Leandro Nicholas R. Poco,
  O=Consilio Operazioni Inc., SHA-256
  `000af073b171ac1e92ebc8d9afbc5422d72495b113c1ce2359c59ff6313f6b3e`.
  This is **the old, exposed upload key** (not debug signing, as the
  architect warned). Treated as a test build: installed on the emulator only,
  never copied off this Mac.
- **Gradle priority — a deviation to know about.** The architect's note about
  `GRADLE_OPTS="-Dorg.gradle.daemon=false"` reached me after this build had
  started, so this build ran *without* that flag. The daemons it started were
  children of the `taskpolicy -b` shell; `ps` after the build showed every
  `GradleDaemon`/`KotlinCompileDaemon` at **pri 4** (nothing above 4). I then
  ran `gradlew --stop`. I did not run a second build, so the flag has not
  been exercised by me; use it for the next one.

## 2. Emulator check (headless, background priority)

Setup (you approved the download in chat): `sdkmanager emulator` and
`system-images;android-34;google_apis;arm64-v8a` into
`~/Library/Android/sdk` (the SDK had neither), AVD `ssa_test`, started with
`-no-window -no-audio`. Only `emulator-5554` was ever attached; I always
addressed it explicitly; none of your devices.

| Check | Result |
|---|---|
| Boots at background priority | yes, ~2 min, then two System UI "not responding" dialogs until it settled |
| App installs and launches | **yes** (cold start ~14 s) — first-run screen |
| Tutorial, location **refused** → samples | **pass**: "Your location is not available: Location not allowed…", Intramuros / Ciutat Vella offered |
| A sample installs and draws | **pass**: Intramuros opens, tutorial card 1 of 10, map and NACH legend render; Library card shows the walkable study |
| No Apple search / iCloud / Mac update check | **by code, not by eye**: `apple_search.dart` (iOS/macOS only), `cloud_sync.dart:157` (iOS/macOS only), `mac_update.dart:169` (macOS only) |
| Tutorial with emulator location (`adb emu geo fix`) | **not completed** — see below |
| Region study; motorway switch | **not run** |

**The stop.** After I granted location (via `pm grant`, emulator only) and set
a fix near Intramuros, the tutorial sat at "Finding where you are…", then
Android showed "SpaceSyntaxApp isn't responding" (input dispatch timed out;
guest load 19, host load 37) and stayed that way for ~5 minutes while I
waited. System UI itself had timed out the same way earlier, which points to
a starved emulator rather than the app — but I **cannot prove it** from here,
and an Android-only hang in the location call is not excluded. I stopped the
emulator (`emu kill`), did not raise any priority, and did not touch app code.
To finish the checklist someone must either allow the emulator a normal
priority for a short window (your call, PlaceWright) or run the same steps
when the Mac is quiet.

**Two Android-only things noticed, not fixed** (brief: report first):
1. `app/lib/device_budget.dart:260` — the "High crash risk on this device"
   text says "**iOS** will probably stop the run" on any non-Mac platform,
   so an Android phone would read "iOS". Wording only.
2. The Library card for the sample reads "**0 km**" (the Intramuros sample).
   May be identical on iOS; not checked.

Screenshots (padded, not cropped, to 9:16 = 1350×2400, from the emulator):
`docs/play/screenshots/android-1-library.png`, `android-2-map-tutorial.png`,
`android-3-welcome.png`, `android-4-no-location-fallback.png`. No results-map
screenshot exists yet: the sample's analysis view was reached only while the
tutorial card covered it. Replace `android-2` with a clean results capture when
the emulator can be run properly.

## 3. Key rotation — ready for you, not run

`tools/make-android-key.sh` changed (diff is small):
- `--rotate` still **moves** the old keystore **and** its `key.properties`
  into `~/keys/retired-YYYYMMDD/` (contents never opened or printed; never
  deleted). New: if that folder already exists it adds a time suffix instead
  of mixing into it.
- The password is **no longer generated by the script**. It asks **you** to
  type it (hidden, twice, 6+ characters; must be run in a Terminal window),
  hands it to `keytool` through the environment (not the command line), and
  writes it only to the chmod-600 `~/keys/spacesyntaxapp/key.properties` that
  Gradle needs. It prints only the alias, validity and SHA-256 fingerprint.
  I have not run it and have not read any key or password file.

**The exact command for you** (in your own Terminal):

```
cd ~/dev/ssa-round43 && tools/make-android-key.sh --rotate
```

(Run it from the worktree, or from wherever `main` ends up with this change.)
Afterwards back up both files in `~/keys` somewhere that is not this Mac.
Until you do, the existing `~/keys/spacesyntaxapp/key.properties` still points
at the old keystore, which is why the APK above carries the old signature.

## 4. Play materials (`docs/play/listing.md`)

Updated: asset list and a warning that the 29 Aug bundle must never be
uploaded; the full description now mentions the tutorial; new bullets
(walkable networks and whole regions, motorway switch, search, legend with
values, tablet layouts); a 500-character **release-notes** line for build 43
(including that NAIN values differ from earlier builds); a "Data safety and
App-content answers for this release" block — Location unchanged in kind but
now also covers the tutorial's first study; on Android only map and imagery
requests leave the device (no Apple search, no iCloud, no update check);
permissions INTERNET + fine/coarse location only; policy URL. No new data
type is added to the form.

## 5. Privacy policy

`docs/play/privacy-policy.md` is brought up to date (8 October 2026): says it
covers Android, iPhone/iPad and Mac; names the Overpass servers the app
currently tries (overpass.private.coffee, overpass.kumi.systems,
maps.mail.ru — **architect: check you are content naming them**); adds a
per-platform table; clarifies iCloud is optional.

Prepared in a local clone, **not pushed**: `~/dev/ss-extracts` —
`privacy-policy.md` (new, identical to the docs file) and a one-line link
appended to `README.md`; both uncommitted. After your yes: commit and push
from there; the address will be
`https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`.
README line added:

> Privacy policy for the SpaceSyntaxApp apps: [privacy-policy.md](privacy-policy.md)

Full text of `privacy-policy.md` as prepared:

---

# SpaceSyntaxApp — Privacy Policy

_Last updated: 8 October 2026_

SpaceSyntaxApp is a space syntax analysis tool for street networks. It is
made by Leandro Nicholas R. Poco (Consilio Operazioni Inc., Metro Manila,
Philippines).

**The short version: the app has no accounts, no analytics, no advertising and
no tracking of any kind. Your studies stay on your device.**

This policy covers the SpaceSyntaxApp apps for Android, iPhone and iPad, and
Mac. Where a platform differs, the text says so; the table at the end of
"What leaves your device" gathers it in one place.

## What the app does with your location

If you tap the location button on the pin screen or the map-region screen, or
choose to start the tutorial from where you are, the app asks Android or iOS
for your current position and uses it to centre the map (for the tutorial, to
place a small first study there). That coordinate is used on the device to choose which part of the world
to analyse. It is not stored by us, not attached to any identity, and not sent
to us — we operate no servers and receive nothing.

You never have to use it. You can type coordinates or pan the map instead, and
the app works identically; the tutorial runs on a sample study included with
the app instead.

## What leaves your device

To draw a map and analyse a street network, the app requests data from public
services, exactly as any map application does. Those requests necessarily
reveal your device's IP address and the map area being requested to the
service concerned:

- **OpenStreetMap road-centre-line data**, from pre-built extracts hosted on
  GitHub and, where no extract exists, from public Overpass API servers
  (currently several public instances, among them
  overpass.private.coffee, overpass.kumi.systems and maps.mail.ru; the app
  tries them in turn and the list may change). The request names the area
  being studied.
- **Satellite imagery tiles**, from Esri's World Imagery service.
- **Apple's map search, only if you type in the search field** (iPhone, iPad
  and Mac). What you type, together with the area the map is showing so that
  suggestions are nearby ones, is sent to Apple's map search. Street and
  square names from the maps already on your device are searched on the
  device and never sent; nothing goes to Apple unless you type. The Android
  app has no Apple search.
- **The Mac app's update check.** Once a day at most, the Mac app checks a
  small file on GitHub to see whether a newer build exists. It sends nothing
  about you or your studies.

These services have their own privacy practices, which we do not control. The
map, imagery and search requests carry the map area you are working in —
which, if you used the location button or started the tutorial from where you
are, is derived from where you were standing.

| | Android | iPhone / iPad | Mac |
|---|---|---|---|
| Map and street data (GitHub extracts, Overpass) | yes | yes | yes |
| Satellite imagery (Esri) | yes | yes | yes |
| Apple map search (only when you type) | no | yes | yes |
| iCloud copy of a study's setup | no | yes, if you use iCloud | yes, if you use iCloud |
| Daily update check (GitHub) | no | no (updates come through the App Store / TestFlight) | yes |

Nothing else leaves the device. The street networks you analyse, the results,
your manual corrections and your notes are written to the app's private
storage on the device.

## Sync between your own devices

On Apple devices, the app can copy a study's *setup* — its pin, radii and your
manual corrections, around two kilobytes — through your own private iCloud
account, so the same study appears on your other Apple devices. That data is
held in your iCloud account, not by us, and we cannot see it. Results are
never synced. This feature does not exist on Android, where studies remain
local to the device. It is optional and works only if you are signed in to
iCloud with the app allowed to use it.

## Exports

Exported files — analysis bundles, atlas PDFs, snapshots — are written to your
device. They go somewhere else only when you deliberately share them.

## Children

The app is a professional research tool and is not directed at children.

## Deletion

Deleting a study inside the app deletes it from the device. Uninstalling the
app removes everything it stored. As we hold no data about you, there is
nothing for you to request from us.

## Changes

If this policy changes, the revised version will be published at this address
with a new date at the top.

## Contact

Leandro Nicholas R. Poco — leandro.poco@gmail.com

---

Street network data © OpenStreetMap contributors, licensed under the Open
Database License (ODbL). Imagery © Esri and its data providers.

---

## Not done / open

- The remaining emulator checks (section 2), and a clean results screenshot.
- The two Android wording notes (device_budget text; "0 km").
- Play bundle: after you make the new key.
- Overpass servers named in the policy: confirm.

---

# A2 — after the architect's review of step A

Docs and one script only; no `app/` or `core/` change, no build, no emulator.
`main` pushed; `main` merged into `round43` (brings the review in).

## What changed

1. **Privacy policy names all four Overpass servers** the app uses
   (`app/lib/overpass.dart:11-14`): overpass-api.de, overpass.kumi.systems,
   maps.mail.ru, overpass.private.coffee. The corrected file was copied to
   `~/dev/ss-extracts/privacy-policy.md`; **nothing committed or pushed in
   `ss-extracts`** (its working tree: `README.md` modified, `privacy-policy.md`
   untracked).
2. **`docs/play/listing.md`**: the "Note on hosting" options are replaced by
   the decision — the policy lives in the public `ss-extracts` repo at
   `https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md`,
   published only after the owner's yes.
3. **`tools/make-android-key.sh`**: the password is now asked for (both
   prompts, the match check and the length check) **before** the old key is
   retired, so a mistyped pair changes nothing — the message says "nothing
   created, nothing retired". An existing key without `--rotate` is still
   refused before anything is asked. Syntax-checked only (`zsh -n`); **not
   run**, and nothing under `~/keys` was read.

## The owner's exact command for the rotation

In a Terminal window (it needs a keyboard; it refuses to run without one):

```
cd ~/dev/ssa-round43 && tools/make-android-key.sh --rotate
```

It asks for the new password twice (hidden); only then does it move the old
keystore and its password file to `~/keys/retired-<date>` and create the new
key. Back both files in `~/keys` up somewhere that is not this Mac.

## Final privacy-policy text (as in `docs/play/privacy-policy.md` and the `ss-extracts` copy)

---

# SpaceSyntaxApp — Privacy Policy

_Last updated: 8 October 2026_

SpaceSyntaxApp is a space syntax analysis tool for street networks. It is
made by Leandro Nicholas R. Poco (Consilio Operazioni Inc., Metro Manila,
Philippines).

**The short version: the app has no accounts, no analytics, no advertising and
no tracking of any kind. Your studies stay on your device.**

This policy covers the SpaceSyntaxApp apps for Android, iPhone and iPad, and
Mac. Where a platform differs, the text says so; the table at the end of
"What leaves your device" gathers it in one place.

## What the app does with your location

If you tap the location button on the pin screen or the map-region screen, or
choose to start the tutorial from where you are, the app asks Android or iOS
for your current position and uses it to centre the map (for the tutorial, to
place a small first study there). That coordinate is used on the device to choose which part of the world
to analyse. It is not stored by us, not attached to any identity, and not sent
to us — we operate no servers and receive nothing.

You never have to use it. You can type coordinates or pan the map instead, and
the app works identically; the tutorial runs on a sample study included with
the app instead.

## What leaves your device

To draw a map and analyse a street network, the app requests data from public
services, exactly as any map application does. Those requests necessarily
reveal your device's IP address and the map area being requested to the
service concerned:

- **OpenStreetMap road-centre-line data**, from pre-built extracts hosted on
  GitHub and, where no extract exists, from public Overpass API servers
  (currently four public instances: overpass-api.de, overpass.kumi.systems,
  maps.mail.ru and overpass.private.coffee; the app tries them in turn and the
  list may change). The request names the area
  being studied.
- **Satellite imagery tiles**, from Esri's World Imagery service.
- **Apple's map search, only if you type in the search field** (iPhone, iPad
  and Mac). What you type, together with the area the map is showing so that
  suggestions are nearby ones, is sent to Apple's map search. Street and
  square names from the maps already on your device are searched on the
  device and never sent; nothing goes to Apple unless you type. The Android
  app has no Apple search.
- **The Mac app's update check.** Once a day at most, the Mac app checks a
  small file on GitHub to see whether a newer build exists. It sends nothing
  about you or your studies.

These services have their own privacy practices, which we do not control. The
map, imagery and search requests carry the map area you are working in —
which, if you used the location button or started the tutorial from where you
are, is derived from where you were standing.

| | Android | iPhone / iPad | Mac |
|---|---|---|---|
| Map and street data (GitHub extracts, Overpass) | yes | yes | yes |
| Satellite imagery (Esri) | yes | yes | yes |
| Apple map search (only when you type) | no | yes | yes |
| iCloud copy of a study's setup | no | yes, if you use iCloud | yes, if you use iCloud |
| Daily update check (GitHub) | no | no (updates come through the App Store / TestFlight) | yes |

Nothing else leaves the device. The street networks you analyse, the results,
your manual corrections and your notes are written to the app's private
storage on the device.

## Sync between your own devices

On Apple devices, the app can copy a study's *setup* — its pin, radii and your
manual corrections, around two kilobytes — through your own private iCloud
account, so the same study appears on your other Apple devices. That data is
held in your iCloud account, not by us, and we cannot see it. Results are
never synced. This feature does not exist on Android, where studies remain
local to the device. It is optional and works only if you are signed in to
iCloud with the app allowed to use it.

## Exports

Exported files — analysis bundles, atlas PDFs, snapshots — are written to your
device. They go somewhere else only when you deliberately share them.

## Children

The app is a professional research tool and is not directed at children.

## Deletion

Deleting a study inside the app deletes it from the device. Uninstalling the
app removes everything it stored. As we hold no data about you, there is
nothing for you to request from us.

## Changes

If this policy changes, the revised version will be published at this address
with a new date at the top.

## Contact

Leandro Nicholas R. Poco — leandro.poco@gmail.com

---

Street network data © OpenStreetMap contributors, licensed under the Open
Database License (ODbL). Imagery © Esri and its data providers.
