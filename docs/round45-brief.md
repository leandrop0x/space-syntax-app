# Round 45 — brief

**Written for the coding session that implements it.** Build 44 shipped on
15 October (TestFlight 44 VALID; Mac `mac-44` published; Play closed test
approved). Round 43's record: `docs/round43-brief.md`. Target: **build 45**.
Scope: punchlist **P35** (send a study to a nearby device over local Wi-Fi),
**P34** (pins sync between Android devices through Google Drive) and
over-the-air Android updates with Shorebird (step 3). No
build is cut without a change summary and the owner's approval.

**Rules that do not bend:**
- **Hand off at the end of each round or build, before any pause longer than
  a day, or at 90% of the context window — whichever comes first** (owner,
  15 Oct) — every window; `docs/handover-prompts.md`.
- **Never compete with PlaceWright.** Every heavy command (`cargo`, `flutter
  test`, builds) runs prefixed with `taskpolicy -b`. Android/Gradle commands
  also run with `GRADLE_OPTS="-Dorg.gradle.daemon=false"` (Gradle's daemon
  escapes `taskpolicy`). Where only the slowdown fails a test, use
  `flutter test --ignore-timeouts`; never weaken a test.
- **No engine change this round.** `core/` is not touched; if a step seems to
  need it, stop and ask.
- `pubspec.yaml`'s version is not bumped (new dependencies may be added where
  a step says so). Nothing is built for release, installed, uploaded or
  published. Never drive the app GUI; never read the owner's app folder in a
  test or a gate. Never touch `keys/`, keystores, `key.properties` or any
  password.
- Work in `~/dev/ssa-round45` on branch `round45` (from `main`), never on
  `main`. Work from the `~/Dropbox/…` path, never `/Volumes/…`. When
  instructions conflict, stop and ask; if a permission is denied, stop and
  say so.
- Every library or platform claim this brief marks **(verify)** is the
  architect's recall, not a checked fact: check it against the package's own
  docs or a run before relying on it, and say in the report what you found.

**Order:** step 1 (P35) first — it needs no accounts and no outside setup.
Step 2 (P34) starts only when the architect says the Google Cloud setup
(step 0) is done.

---

## Step 0 — outside setup for P34 (architect and owner; NOT the coder)

1. **Owner decides** which Google account owns the Google Cloud project that
   holds the OAuth client (architect's recommendation: the same personal
   account as Play Console, "PlaceWright"). Public contact on the consent
   screen: **bydesign@consilio.ltd**, never the Gmail.
2. Architect, with the owner's yes, in Chrome: create the project, enable the
   Drive API, set up the OAuth consent screen (scope `drive.appdata` only),
   and create Android OAuth clients for package `dev.leandrop0x.foreground`
   with the SHA-1 of **each** signing key the app reaches users with — Play
   App Signing key (from Play Console → App integrity), the new upload key,
   and the debug key used for the emulator. Never the retired key
   (SHA-256 `000af073…6b3e`).
3. Architect settles before step 2 ships: whether `drive.appdata` needs
   Google's app verification for production; the consent screen's "Testing"
   limits; how the Data safety form must change; the privacy-policy
   paragraph (`ss-extracts`). Findings recorded at the end of this brief.

**Findings so far (architect, 15 Oct; documentation lookup, not yet checked
in the console):**
- `drive.appdata` is listed by Google as **non-sensitive**, so it needs only
  basic verification, not the sensitive-scope review
  (developers.google.com/identity/protocols/oauth2/production-readiness/sensitive-scope-verification).
- While the consent screen is in **Testing**, refresh tokens **expire after
  7 days**: the owner's phones would have to sign in again every week.
  Publish the screen to **In production** before the owner's device check.
- The Android OAuth client needs the **Play App Signing** SHA-1 (Play
  Console → App integrity; check it against the downloaded
  `deployment_cert.der`, because the console has been reported to show the
  wrong one), plus the upload key and debug key for locally signed builds.
- Data safety: Play counts anything that leaves the device as "collected".
  Sending pins to the user's own Drive is probably **collected** (location,
  user-chosen). Whether it is also "shared" is unclear. Settle this before
  shipping.

---

## Step 1 — P35: send a finished study to a nearby device over local Wi-Fi

**Owner, 15 Oct:** *"yes add that"* (punchlist P35). Bluetooth cannot cross
Android↔Apple and is far too slow for study bundles of hundreds of MB; Quick
Share and AirDrop each stay in their own family.

**What the analyst sees:**
- *Send to another device* (the study's share action in the Library,
  `studies_screen.dart` ~l. 411) gains a choice: **Share…** (today's share
  sheet, unchanged) or **Nearby (same Wi-Fi)**.
- **Nearby** writes the bundle exactly as today (`writeStudyTransfer`), then
  shows a screen with a **QR code**, the study's name and size, a **short
  typed code** underneath (for a Mac, or any device without a camera), the
  line *"Both devices must be on the same Wi-Fi or hotspot"*, a progress bar
  once the other device starts, and **Stop**. When the transfer finishes it
  says so and closes.
- **Library → Receive** (next to the existing import, ~l. 465) opens the
  camera to scan the QR, with **Type the code instead** beneath. It downloads
  with a progress bar and **Cancel**, then hands the file to the existing
  `importFile` — the study opens with its results, no re-run.
- Works in every direction between Android, iPhone, iPad and Mac. No
  internet, no server, no account.

**How it works (the design; deviations need the architect's yes):**
1. **Sender:** a `dart:io` `HttpServer` bound to this device's own private
   IPv4 address on the Wi-Fi/hotspot interface (not `0.0.0.0`), ephemeral
   port. It serves exactly one path, `/<token>`, where the token is 128 bits
   from `Random.secure()`, base64url. Any other path, or any request whose
   source address is not a private/link-local address (10/8, 172.16/12,
   192.168/16, 169.254/16), gets 404 and is logged. After **one** completed
   download, or **Stop**, or **10 minutes**, the server closes and the
   temporary bundle is deleted. Stream the file; never load it into memory.
   If the device has no private IPv4 address, say *"Join a Wi-Fi network or
   hotspot first"* and do not start.
2. **QR payload:** a small JSON or URI with: format version, host, port,
   token, file size, **SHA-256 of the bundle**, and the study's display name.
   Keep it short enough for a readable QR at phone size.
3. **Typed code:** the same information for a person to type. Proposed:
   `<host>:<port>` plus a code made from the token (show the token in groups
   of 4). The SHA-256 cannot be typed; with a typed code the receiver still
   checks the size and that `importFile` accepts the zip. Say in the report
   what the code looks like.
4. **Receiver:** `dart:io` `HttpClient`; refuses any host that is not a
   private/link-local IPv4; streams to a temporary file in the app's own
   folder, then checks size and (from a QR) the SHA-256 before calling
   `importFile`. A mismatch deletes the file and says so. Cancel deletes the
   partial file.
5. **Plain HTTP on the local network is accepted for this step** (one-time
   token, private addresses only, integrity checked by hash). Do not add TLS.

**Platform changes (each named in the report and the change summary):**
- **iOS:** `NSLocalNetworkUsageDescription` (*"Sends a finished study
  straight to your other device on the same Wi-Fi. Nothing goes over the
  internet."*); `NSCameraUsageDescription` (*"Scans the code shown by your
  other device to receive a study."*); ATS `NSAllowsLocalNetworking` if plain
  HTTP to a LAN address is refused without it **(verify)**.
- **macOS:** add `com.apple.security.network.server` and
  `com.apple.security.device.camera` to **both** `Release.entitlements` and
  `DebugProfile.entitlements`; camera purpose string in the Mac Info.plist.
- **Android:** `android.permission.CAMERA`, asked only when *Receive* opens
  the scanner; `<uses-feature android:name="android.hardware.camera"
  android:required="false"/>` so Play still offers the app to devices
  without a camera. Confirm that `dart:io` cleartext to a LAN address works
  **without** loosening the network-security config **(verify)**; if it does
  not, stop and report — do not add `usesCleartextTraffic` on your own.
  No other permission.
- **QR packages:** `qr_flutter` to draw; `mobile_scanner` to scan (it uses
  Apple Vision on iOS/macOS and Google ML Kit on Android **(verify)**). Report
  the Android choice (bundled vs Play-services model), the size it adds to
  the APK, and whether ML Kit sends anything off the device (Data safety).

**Tests (headless; nothing on a real network beyond loopback):**
- A server/client pair on loopback in a test-only mode (production code
  refuses loopback; the test flag is not reachable from the UI): a full
  transfer of a real study bundle → `importFile` → the same study, results
  byte-identical to the source folder.
- Wrong token → 404; second download after a completed one → refused;
  timeout closes; hash mismatch → file deleted, clear message; truncated
  transfer → partial file deleted; non-private host in a QR → refused before
  any connection.
- The QR payload and the typed code round-trip through their parsers.
- Address filter: a table of addresses (private, link-local, public,
  loopback, IPv6) through the "is private" rule.

**Report** in `docs/round45-step1.md`: what changed, every new permission,
entitlement and dependency (with size added), the (verify) findings, and the
gate — `flutter analyze` clean; the app suite **three times** at background
priority; `cargo test` untouched (no `core/` change — show `git diff --stat
main -- core` empty). Commit, push `round45`, stop.

---

## Step 2 — P34: pins and corrections sync between Android devices (Google Drive)

**Starts only when the architect confirms step 0 is done.**

**Owner, 15 Oct:** *"lets program that into the next build order"*
(punchlist P34). iPhone, iPad and Mac sync pins and corrections through the
iCloud key-value store (`cloud_sync.dart`, issue #26); Android has nothing.

**What travels — unchanged from iCloud:** each study's `CloudStudy` JSON
(pin, settings, name, corrections; ~2 KB). **Results never sync.** Samples
and work folders never travel (P29). Region, walkable and vehicular keep
their separate prefixes (`studyr:`, `studyw:`, `study:`).

**Design:**
1. **One seam.** Every caller already goes through `CloudSync.available /
   pull / push / onRemoteChange` and `syncStudies` (`pipeline.dart` ×3,
   `studies_screen.dart`). Keep those signatures; behind them, iOS/macOS use
   the existing method channel unchanged, Android uses a new Drive backend.
   `syncStudies`' rules (last writer wins per study, nothing ever deleted by
   syncing) are not changed. Apple code paths must behave byte-for-byte as
   before — a test proves the iOS/macOS branch is untouched.
2. **Drive backend:** the user's Drive **app-data folder** only (scope
   `drive.appdata`; nothing else). One file per study, named exactly as the
   iCloud key (`study:<id>.json` etc. — or a filesystem-safe equivalent;
   say which), content exactly the iCloud value. `pull` lists and reads the
   folder; `push` creates or updates one file. Packages: `google_sign_in`
   plus `googleapis`. `google_sign_in` is at 7.x: sign-in no longer returns
   an access token. You get one through `authorizationClient`
   (`authorizationForScopes`, then `authorizeScopes` if that is null)
   **(verify against pub.dev)**.
3. **No push notifications from Drive:** "remote change" = the Library
   re-syncs when the app comes to the foreground and when the Library opens,
   at most once a minute.
4. **Off by default.** Library → settings gains **"Sync pins with Google
   Drive"** (Android only). Turning it on signs in and asks for the Drive
   permission; turning it off signs out and stops syncing (it deletes
   nothing, here or in Drive). The line under it: *"Pins and corrections
   only — results stay on this phone. Stored in your own Google Drive."*
   Any sign-in or network failure leaves the app working locally, as the
   iCloud path does.
5. **Android↔Apple sync is out of scope** (iCloud and Drive do not talk to
   each other). Results keep travelling as study bundles (step 1, or the
   share sheet).

**Tests:** the Drive backend behind an interface with a fake in tests:
publish, pull, last-writer-wins, nothing deleted, samples and work folders
never pushed, region/walkable prefixes kept apart, a malformed file skipped.
A test that the Apple branch still calls the method channel exactly as
before. No test touches a real Google account.

**Report** in `docs/round45-step2.md`, same gate as step 1, plus every new
dependency and Android manifest change. Commit, push `round45`, stop. The
architect then checks on the emulator with the debug OAuth client
(two emulator profiles or a wipe-and-restore), and the owner checks on his
own phones.

---

## Step 3 — over-the-air Android updates with Shorebird (build 45 is the base)

**Owner, 15 Oct:** *"Yes — add Shorebird as round 45 step 3, Android, build 45
as the base."* He wants Android updates to arrive over the air, as
PlaceWright's do (PlaceWright is an Expo app and uses `expo-updates`;
Shorebird is the Flutter equivalent). Android only; iPhone, iPad and Mac are
unchanged.

**What it can and cannot update (Shorebird's docs, architect's lookup, 15 Oct):**
Dart code only: screens, wording, logic, the atlas. The Rust engine (a native
library), new permissions, new plugins and assets **cannot** be patched.
Those still need a full Play release. Shorebird refuses native differences by
default; **never override that.**

**Before the coder starts (architect, with the owner):**
1. The owner creates or signs in to the Shorebird account (`shorebird login`,
   his own sign-in; free plan, 5,000 patch installs a month). Contact on the
   account: bydesign@consilio.ltd.
2. The Shorebird CLI is installed on this Mac with the owner's yes, from
   Shorebird's official installer. It brings its own copy of Flutter in
   `~/.shorebird`; `~/dev/flutter` (3.47.1 stable) is not touched.

**Do (coder):**
1. `git merge main` into `round45` first (this step's brief is on `main`).
2. `shorebird init` in `app/`. It adds `shorebird.yaml` (the app id is
   public, not a secret) and lists it under `flutter: assets:` in
   `pubspec.yaml`. That asset line is the only `pubspec.yaml` change allowed:
   no version bump. Keep `auto_update: true`.
3. Report the Flutter version Shorebird builds with (`shorebird doctor`) and
   how it compares with 3.47.1. If they differ, list what changes (run the
   app suite under Shorebird's Flutter too). If they cannot be matched, stop
   and ask.
4. Teach `tools/build-android.sh play` to build the Play bundle with
   `shorebird release android` in place of `flutter build appbundle`, same
   flags, same signing (the upload key through the existing
   `key.properties`, which you never read), same output path. The test-APK
   path stays plain `flutter build apk`. Keep `taskpolicy -b` and
   `GRADLE_OPTS="-Dorg.gradle.daemon=false"`. **Do not run the release
   command:** `shorebird release` uploads release metadata to Shorebird's
   servers, so it runs only at build 45 with the owner's yes. Prove the
   script change with a dry run (`--dry-run` if Shorebird has it, otherwise
   show the exact command it would run).
5. Add `tools/patch-android.sh`: builds a patch against a named release
   (`shorebird patch android --release-version 1.0.0+NN`), first to
   Shorebird's **staging** track if it has one **(verify)**, never straight
   to all users. It refuses to run without a release version argument. Do
   not run it.
6. In the app, nothing visible changes. If Shorebird's `shorebird_code_push`
   package is needed to show "update ready, restart to apply", propose it in
   the report and don't add it.

**Report** in `docs/round45-step3.md`: the Flutter version question, every
changed file, the dry-run output, what Shorebird's updater contacts on the
device (domains) for the Data safety form, and whether the APK size changed.
Gate as step 1 (analyze clean, app suite three times). Commit, push
`round45`, stop.

**After build 45 (architect's recipe, recorded here):** a patch is a publish.
It needs a change summary and the owner's yes, like any upload. The architect
checks the patch is built against the exact build-45 release commit with
only Dart changes, sends it to staging, checks it on a test phone, then
promotes it. Rollback: `shorebird patches rollback`, or the console.

---

## Before build 45 (architect)

- Change summary `docs/build-45-change-summary.md` for the owner's approval.
- The build-44 verification recipe changes: the AAB's permissions are now
  INTERNET, fine/coarse location and **CAMERA** (anything else: stop); the
  Mac app's entitlements gain network.server and camera; the IPA's
  Info.plist gains the local-network and camera purpose strings.
- Play Console: Data safety form updated (camera; Drive sync; Shorebird's
  update check) and the privacy policy paragraph live **before** the bundle
  goes to any track.
- The AAB is now built by `shorebird release android`: the owner's yes for
  build 45 covers that release's upload to Shorebird; check the AAB as
  before (signer, versionCode, permissions, 9 engine exports per ABI).

---

## Review — step 1 (architect, 15 Oct, `round45` at `47cbd7a`) — ACCEPTED, step 1b to follow

**Re-run in a separate checkout** (`~/dev/ssa-r45-audit`, `gate_wt.sh`, background priority): engine builds;
`cargo test` 88 + 13 pass on arm64 and on the Intel slice; `flutter analyze` clean; app suite runs 1 and 2
**354 passed, 7 skipped**. Run 3's last output line was the motorway-switch end-to-end test, not "All tests
passed". That file alone, three more times: 21/21 each. It is not step 1's code (no shared path); logged
against the known intermittent app-suite failure (round 43: 2 of 23 runs, cause unknown). `core/` unchanged.

**Read against the brief:** the design is followed. The server binds the private address and serves only
`GET /<token>`. It refuses non-private sources, closes after one complete download, Stop or 10 minutes,
deletes the bundle, and streams it. The receiver checks the host before connecting, streams, checks size
and hash, and deletes on any failure. Tests cover what loopback can.

**Rulings:**
- Crockford base32 token (128 bits): **accepted**; it is the right call for a typed code.
- `crypto` as a direct dependency: **accepted**.
- `ACCESS_NETWORK_STATE` (from ML Kit): **accepted**. It is a normal permission with no prompt, and the
  build-45 recipe now expects INTERNET, fine/coarse location, CAMERA and ACCESS_NETWORK_STATE (plus the
  app's own `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`); anything else: stop. Do not strip it.
- Bundled ML Kit model: **accepted for now.** The architect checks Google's ML Kit data disclosure before the
  Data safety form, and measures the size on the build-45 AAB.
- The debug APK built to read the merged manifest was useful, but any `flutter build` needs the architect's
  yes first, debug or not. Gradle forked a daemon despite `GRADLE_OPTS`: after any Android build, check for
  daemons and stop your own.

**Step 1b — do (Sonnet, same window):**
1. **Redirects and proxies.** `receiveNearby`'s `HttpClient` follows redirects by default, so a device on
   the same Wi-Fi answering at that address could send the receiver to an internet address. That gets
   around "refused off the local network". Set `followRedirects = false` (and `maxRedirects = 0`) on the
   request and `findProxy = (_) => 'DIRECT'` on the client; treat any 3xx as refused. **Test:** a loopback
   server that answers 302 to another loopback port, which records connection attempts → refused, and the
   second port sees no connection.
2. **Import without loading the whole zip into memory.** `importFile` does `readAsBytesSync()` +
   `ZipDecoder().decodeBytes`. A study bundle of several hundred MB can exhaust a phone's memory, and P35
   exists for exactly those bundles. Read the zip from the file (archive 3.6: `InputFileStream` +
   `ZipDecoder().decodeBuffer`, extracting entry by entry to disk) **(verify the API)**. The same checks,
   messages and results apply to every import path. **Test:** the existing import tests unchanged, plus
   step 1's round trip still byte-identical. Say in the report what peak memory looks like (a rough
   measure is fine).
3. Same gate as step 1. Report as a "Step 1b" section in `docs/round45-step1.md`; commit, push `round45`,
   stop.

## Review — step 1b (architect, 16 Oct, `round45` at `bce4d99`) — ACCEPTED

Re-run in `~/dev/ssa-r45-audit` at `bce4d99`: `cargo test` 88 + 13 pass on arm64 and on the Intel slice;
`flutter analyze` clean; app suite **355 passed, 7 skipped, three runs of three**. The receiver no longer
follows redirects or uses a proxy (any 3xx is refused, and the test shows the second address is never
contacted). `importFile` streams from the file and inflates entries straight to disk (the coder found that
archive's own `writeContent` would still read a whole entry into memory). Peak memory on a 200 MB study is
1143 → 182 MB on the Mac. Entry names are reduced to their last segment, so nothing is written outside the
study folder.

**Open for the device check (build 45):** a real transfer phone↔phone and phone↔Mac (camera, local-network
prompt, Android plain HTTP without a security-config change), and memory on a phone. Note for the Windows
port: entry names are split on `/` only.

**P35 code is complete.** Next: step 3 (Shorebird) once the owner has signed in and approved the install;
step 2 (P34) once the Google account is chosen.

## Step 3 — setup done (architect, 16 Oct)

The owner approved the install ("Yes, install the Shorebird CLI on this Mac"). Shorebird 1.6.128 is cloned into
`~/.shorebird` by hand: the official installer would also have added a PATH line to `~/.zshrc`, so that line
was not added. Call it as `~/.shorebird/bin/shorebird`. It bundles **Flutter 3.47.7**; `~/dev/flutter` is 3.47.1.
The owner signed in (`shorebird login`, 16 Oct). The credentials file under `~/Library/Application Support/shorebird/`
is a secret: never read or print it. Step 3 is released to the coder.

## Review — step 3 (architect, 16 Oct, `round45` at `ac83a59`) — ACCEPTED

Re-run in `~/dev/ssa-r45-audit` at `ac83a59`: `cargo test` 88 + 13 pass on arm64 and on the Intel slice;
`flutter analyze` clean; app suite **355 passed, 7 skipped, three runs of three**. My own
`DRY_RUN=1 tools/build-android.sh play` prints `shorebird release android --artifact aab --flutter-version 3.47.1`.
`app/macos` is byte-identical to step 1: `shorebird init`'s `allow-unsigned-executable-memory` "fix" was
reverted (good catch; **never accept that fix**). The nearby test now polls instead of sleeping, with the same
assertions. `core/` unchanged.

**Rulings:**
- Releases pinned to `~/dev/flutter`'s version (3.47.1) via `--flutter-version`: **accepted**; it is better
  than the brief's fallback. No suite run under 3.47.7 is needed.
- No "restart to apply" prompt (`shorebird_code_push`): **not now.** Patches apply on the next launch.
- `auto_update: true`: kept.

**For build 45 (architect's recipe additions):**
- `shorebird release` asks for confirmation. In a non-interactive build, decide at build time whether to
  pass `--no-confirm` (only under the owner's yes for build 45).
- It uploads release metadata, and a version cannot be released twice: bump to `1.0.0+45` first.
- Verify on the AAB, as before: signer (the new upload key), versionCode 45, permissions (INTERNET, fine/coarse,
  CAMERA, ACCESS_NETWORK_STATE + the app's own receiver permission), 9 engine exports per ABI. Also measure
  the size against build 44.
- Before the Data safety form: capture a test phone's traffic on the first launch (Shorebird's update check,
  ML Kit), and confirm the `staging` track exists with the first patch.

**Round 45 code status:** steps 1, 1b, 3 accepted. **Step 2 (P34) waits on the owner's Google-account choice
(step 0).**

## Step 0 — done (architect, 16 Oct; the owner's "go")

**Account:** leandro.poco@gmail.com owns the Google Cloud project. It is never shown to users.
- **Group:** `spacesyntaxapp-support@googlegroups.com` ("SpaceSyntaxApp support"). Anyone can post to it;
  only the owner sees members and messages; replies go out from bydesign@consilio.ltd.
- **Project:** `spacesyntaxapp` (number 991993815670). The Drive API is enabled.
- **Sign-in screen (Google Auth Platform):** app name SpaceSyntaxApp; user support email = the group; audience
  External; developer contact bydesign@consilio.ltd; privacy policy
  https://github.com/leandrop0x/ss-extracts/blob/main/privacy-policy.md (authorized domain github.com); no logo
  (a logo triggers verification). The owner agreed to the Google API Services User Data Policy.
- **Scope:** only `.../auth/drive.appdata`, which Google lists as **non-sensitive**.
- **Android OAuth clients**, all for package `dev.leandrop0x.foreground`, one per SHA-1:
  Play signing key, current `12:4D:15:39:…:D7:75`; Play signing key, earlier A `CC:AB:18:BA:…:4B:E4`; earlier B
  `CD:2E:62:53:…:35:77` (Play Console lists three SHA-1s); upload key `6A:8A:22:70:…:09:C8` (matches the build-44
  AAB's signer); debug key `B0:77:71:79:…:D9:40` (the emulator).
- **Not done:** a Web OAuth client, blocked by the session's safety check because it was not announced to the
  owner beforehand. If `google_sign_in` 7.x on Android needs a `serverClientId`, the coder says so and the
  architect asks the owner first. Publishing status is still **Testing** (refresh tokens expire after 7 days;
  only listed test users can sign in). Move it to **In production** with the owner's yes before the device
  check.

**Step 2 (P34) is released to the coder.**
- **16 Oct, owner's yes ("switch the SpaceSyntaxApp sign-in to In production"):** the publishing status is now
  **In production**. A home page was required first: https://github.com/leandrop0x/ss-extracts. Google showed no
  verification step (no logo, only non-sensitive scopes), and its user cap applies only to sensitive or restricted
  scopes, so it does not apply here.

## Review — step 2 (architect, 16 Oct, `round45` at `b7f91d4`) — design ACCEPTED, step 2b to follow

Read against the brief: one seam (`CloudBackend`); every caller unchanged; the iCloud path moved verbatim, with a
test that it makes exactly the old channel calls. The Drive backend uses `appDataFolder` only, has **no delete
method**, one file per study named as the iCloud key, content equal to the iCloud value, serialised writes, twin
files tolerated, and the switch off by default. No Web client is needed because the app only *authorises*
(`authorizationClient.authorizeScopes`) and never *authenticates*; this is unproven until the emulator run.
The gate is re-run by the architect after 2b.

**Ruling on the Apple flag:** Google's iOS/macOS sign-in SDK must **not** go into the iPhone, iPad or Mac apps for
an Android-only feature. **Step 2b:** replace the `google_sign_in` dependency with the Android implementation
only: `google_sign_in_android` (its pubspec declares Android only) plus `google_sign_in_platform_interface`, and
call the platform interface for the authorisation **(verify that this registers nothing on iOS/macOS, and that the
platform-interface calls cover `authorizeScopes` and the silent headers)**. Proof:
`macos/Flutter/GeneratedPluginRegistrant.swift` back to step 3's content, and no Google sign-in package in the
iOS/macOS plugin lists (`.flutter-plugins-dependencies`). If the platform interface cannot do it, stop and report;
the fallback is a small Android-only method channel to Play services' `AuthorizationClient`. `googleapis` and
`http` are pure Dart and stay.

Other notes: the switch on the Library page is **accepted**. The consent screen is already **In production**
(16 Oct). A `.drive_sync` file restored by Android's backup onto a new phone only means the switch shows on and
syncing waits for authorisation; that is acceptable.

## Review — step 2b (architect, 16 Oct, `round45` at `3669b9b`) — ACCEPTED; round 45's code is complete

My checks: `app/ios` and `app/macos` are byte-identical to step 3 (`git diff ac83a59 3669b9b -- app/ios app/macos`
is empty). `.flutter-plugins-dependencies` lists no Google plugin for iOS or macOS, and only `google_sign_in_android`
for Android. Re-run in `~/dev/ssa-r45-audit` at `3669b9b`: `cargo test` 88 + 13 pass on arm64 and on the Intel slice;
analyze clean; app suite runs 2 and 3 **370 passed, 7 skipped**. Run 1 did not print the pass line. The coder's run
2 failed in `motorway_switch_test.dart` ("engine: no session: run load first"), the known intermittent failure,
which passes alone every time. It is pre-existing (round 43) and not in round 45's code, and **its message is the
first real clue**: a test file reaching the engine before its own `load`, which points to engine session state
shared between test files. Proposed as its own follow-up; it does not block build 45.

**Round 45 accepted:** P35 (steps 1, 1b), P34 (steps 0, 2, 2b), Shorebird (step 3). Next: the build-45 change
summary for the owner.

## OWNER, 16 Oct — BUILD 45 APPROVED

*"Yes, go ahead with build 45 as in the change summary."* (`docs/build-45-change-summary.md`, main `09eb346`).
This covers: merge `round45` into `main`; `1.0.0+44 → 1.0.0+45`; iOS IPA; Mac app + DMG notarized and stapled; the
Android Play bundle via `shorebird release android` (**its upload to Shorebird as release 1.0.0+45 is covered**,
and `--no-confirm` is allowed for this run only) and a test APK. Everything at `taskpolicy -b`, with Gradle's daemon off.
**NOT covered:** TestFlight, `mac-45` / `mac-latest.json`, anything in Play Console, any Shorebird patch.

## Build 45 — Android blocked, architect's ruling (16 Oct)

The coder stopped correctly (`docs/build-45-report.md`): Shorebird has no Android engine artifacts for Flutter
3.47.1 (engine `5d531788…`), so the Gradle build failed before any release was created; nothing went to Shorebird.
iOS and Mac built, and the Mac app is notarized. **Ruling (my step-3 pin, so mine to change):** build Android with
Shorebird's bundled **Flutter 3.47.7**, after the app suite passes three times under 3.47.7 in a separate checkout.
iOS and Mac stay as built (3.47.1). Android now ships on a Flutter six patch releases newer than Apple; this is
recorded, not hidden. Option (d), shipping without Shorebird, is rejected because the owner wants build 45 as
the over-the-air base.

## Build 45 — verified so far (architect, 16 Oct)

**IPA** (`app/build/ios/ipa/SpaceSyntaxApp.ipa`, sha256 `2d4ee65b…c11a`): **PASSES.** 1.0.0 (45); Apple Distribution
(34HB2Y7F9A); profile "SpaceSyntaxApp App Store"; `get-task-allow` false; the camera and local-network purpose
strings present with the brief's wording; 9 engine exports in `Runner`; no Google framework.

**DMG** (`SpaceSyntaxApp-45.dmg`, sha256 `1e383db7…6c64`): **FAILS, not shippable.** It is notarized and stapled
(DMG and app), build 45, engine `x86_64 arm64` with 9 exports each, and has no Google framework. **But the signed
app has no `com.apple.security.device.camera` and no `com.apple.security.network.server`.** The cause:
`tools/build-macos.sh` re-signs with a **hard-coded** entitlements heredoc (l. 114–135). Step 1 changed
`Runner/Release.entitlements` but not that heredoc, and my step-1 review checked the file, not the signed app
(lesson: judge by the final artifact). Without them, Nearby send (listening) and the QR scanner fail on the Mac.
**Fix (coder, after the Android stage):** add both keys to the heredoc. Add a gate to `build-macos.sh` that fails
if the signed app's entitlement keys differ from `Runner/Release.entitlements`' keys, ignoring keys that use
`$(...)`. Then rebuild + notarize the Mac app (covered by the owner's build-45 yes; nothing was uploaded). The
failed DMG may be overwritten; it was never validated.

## Build 45 — main contaminated and cleaned (architect, 16 Oct) — my error

The motorway-flake side session had been editing `app/lib/engine.dart` and `app/lib/pipeline.dart` (unreviewed,
with `DBG rel1–5` prints) in the shared Dropbox tree. My `git commit -am` doc commits **7475b6a** and **fb60c79**
swept those edits into main. That session warned me. Checks: the **IPA** (built 14:30, before the edits) has no
trace of them (0 matches for the debug strings or new symbols): **still PASSES.** The **DMG** (14:51) contains
them (4 matches); it was already failing and is being rebuilt. **Reverted in b1f2fc5:** main's `app/` and `core/`
equal `f9d5cf4` exactly. The coder's 3.47.7 suite checkout was at 7475b6a, so it must be redone at b1f2fc5 (sent).
From now on, doc commits name their paths, and every build tree is checked with `git status` and compared with
the reviewed commit before building.

## Note — a frozen Wi-Fi transfer test in the flake session's run (architect, 16 Oct)

In one of the motorway-flake session's full-suite runs (machine heavily loaded: that session's 10-run loop, the
coder's build-45 suite and my gates), `nearby_test.dart` "study bundle → importFile" stalled. The log at 19:14 shows
every unfinished test in every file as "did not complete", because the session stopped the run; the log gives no
cause. It is not proven to be a product bug. But it exposes a real gap: **`receiveNearby` has a connect timeout
and no idle timeout**, so a sender that goes silent mid-transfer holds the receiver until the user taps Cancel.
**For after build 45** (Dart only, so a fit for the first Shorebird patch, or build 46): an idle timeout on the
receiver (no bytes for 60 s → fail, delete the partial, plain message) with a test, and a look at why the loopback
test can stall under load. It does not block build 45: Cancel works and is tested.

## HOLD — owner, 16 Oct ("hold first") — state at the hold

All windows are held; nothing is running. The coder is stopped with its queued instructions unread. The motorway-flake
session is paused (fix uncommitted in `~/dev/ssa-flake`).
- **IPA:** built and verified, **passes** (`2d4ee65b…c11a`).
- **DMG:** fails (entitlements) and is contaminated; it needs the `build-macos.sh` entitlements fix and a rebuild
  (instruction queued in the coder window).
- **Android AAB:** **built** by the coder at main `bb533e1` (on top of the clean `b1f2fc5`) with Flutter 3.47.7: 71 MB,
  "signed with the upload key" per its log (`/private/tmp/claude-501/b45/play2.log`, `done.log` "PLAY2 EXIT 0"), so
  **Shorebird release 1.0.0+45 was probably created**. Not yet verified by the architect: signer, versionCode,
  permissions, exports, and whether the release exists on Shorebird.
- **The 3.47.7 suite evidence is invalid:** its checkout `~/dev/ssa-b45-3477` was at the contaminated 7475b6a
  (runs 2–4 green, run 1 failed). Redo it at `bb533e1`. The test APK was not built.
**On resume:** verify the AAB; rerun the 3.47.7 suite on clean code; Mac fix + rebuild; test APK; then the Mac
launch check (announced) and the upload questions.

## Build 45 — verified (architect, 16 Oct evening)

- **IPA** `2d4ee65b…`: PASSES (above).
- **DMG** (rebuilt after `771f89b`, 30,820,009 bytes, sha256 `e65afd05…`): **PASSES.** Stapled (DMG and app), build 45,
  "Notarized Developer ID". Entitlements: sandbox, `device.camera`, `network.client`, `network.server`, no
  `allow-unsigned`. Engine x86_64/arm64 with 9 exports each. **No trace of the stray flake edits** (0 matches). No
  Google framework.
- **AAB** (74,258,364 bytes, sha256 `7bb64424…`): versionCode 45; signer = the upload key `6A:8A:22:70…` / SHA-256
  `94:F1:01:11…` (not the retired `000af073…`); 9 exports per ABI (arm64, armeabi-v7a, x86_64); Shorebird's
  `libflutter.so` and `shorebird.yaml` inside. **Shorebird release 1.0.0+45 exists, "android: active", Flutter 3.47.7**
  (`shorebird releases list`).
- **Test APK** (88,422,398 bytes, sha256 `1a0d9ac4…`): the same signer, versionCode 45.
- **Permissions (AAB and APK):** INTERNET, fine/coarse location, CAMERA, ACCESS_NETWORK_STATE, the app's own
  receiver permission **plus `USE_BIOMETRIC` and `USE_FINGERPRINT`**, brought in by Google's sign-in (Credential
  Manager). The recipe said stop on anything else. **Ruling: accepted for 45.** They are normal permissions with no
  prompt and are unused, and the AAB cannot be rebuilt under 1.0.0+45 because the Shorebird release exists.
  **Build 46:** remove both with `tools:node="remove"` after the Drive sign-in is proven on a device. They show in
  Play's permission list; mention them in the Data safety notes.
- **Still owed before any Android upload:** the app suite under Flutter 3.47.7 on clean code (the earlier runs were
  on the contaminated 7475b6a). One thing at a time on this machine.
- **Mac launch check:** not yet done (the owner is told first).
- **Flutter 3.47.7 suite on clean code (architect, 16 Oct):** `~/dev/ssa-r45-audit` at main `9816b0a` (`app/lib`, `app/test`,
  `core` identical to the accepted `3669b9b`), Shorebird's Flutter 3.47.7: analyze clean; **370 passed, 7 skipped, three
  runs of three.** The Android evidence now stands.
- **Mac launch check (16 Oct, announced in chat):** ran from the read-only DMG mount for 20 s, quit cleanly, no crash
  report. **`mac-45` PUBLISHED** on the owner's "just publish it": https://github.com/leandrop0x/ss-extracts/releases/tag/mac-45,
  marked Latest. `mac-latest.json` → 45. Both fetched back: the DMG's sha256 equals the local `e65afd05…3e9a`, and the
  manifest is byte-identical. **Not yet:** TestFlight 45, and anything on Play.
- **TestFlight 45 uploaded (owner's yes, 16 Oct):** `altool` on the verified IPA (`2d4ee65b…` checked just before):
  "UPLOAD SUCCEEDED", delivery `750ae41d-d76c-4b56-9ac7-310fe841e44a`. Minutes later App Store Connect did not yet list
  build 45 (Apple ingests it first; 44 is VALID). Confirm VALID on the next check. **Still not done:** anything on Play.

## Credits page published (owner, 17 Oct: "lets write the credits - go ahead and post it anyway - will do the letter soon")

`ss-extracts` `7fc2839`: new **credits.md** (https://github.com/leandrop0x/ss-extracts/blob/main/credits.md), taken
from the app's Credits screen. It says publicly that **the engine is a port of depthmapX's segtulip analysis
(GPLv3)**, and credits Turner, Varoudis, Koutsolampros, Sailer, the UCL lab, Hillier & Hanson, Kolovou et al.,
the QGIS toolkit, OSM/Geofabrik/Esri. The privacy policy's OSM/Esri footer now links to it. Verified live and
byte-identical.
**Consequences:** (1) the Play listing's "an independent implementation held to exact agreement with depthmapX"
now contradicts the credits page, so **reword it soon** (it needs the owner's yes; Play Console). (2) The Varoudis
letter and opening `core/` under GPLv3 are more pressing now; the owner says "soon". (3) The app's Credits screen
lists **Overture Maps** as an experimental source, but no app code uses Overture, so remove that entry in build 46.
- **Data safety form SAVED (owner's yes, 17 Oct)**, as drafted: location (approximate, precise) collected, optional,
  app functionality, **not ephemeral**; Diagnostics, required, Analytics (ML Kit); Other user-generated content,
  optional, app functionality (Drive sync); Device or other IDs, required, app functionality (Shorebird). Nothing
  shared; encrypted in transit; deletion "yes" → the privacy policy's sync section. **Not yet sent for review**
  (Publishing overview). Proposed: send it together with the reworded listing line.
- **Play listing reworded and SENT FOR REVIEW with the Data safety form (owner's yes, 17 Oct).** The full description
  now says the engine is "a port of the angular segment analysis in depthmapX … (GPLv3)", with a link to credits.md
  (`docs/play/listing.md` updated to match). AI asset declaration (new Play requirement): **all six assets labelled
  AI-made or AI-edited** (icon, feature graphic, four screenshots), per the owner ("everything… you did it"). Both
  changes are "in review" (Google: typically within 7 days). Next on Android: put the build-45 AAB on internal
  testing, a separate yes.
- **Play internal testing: build 45 LIVE (owner's yes, 17 Oct).** The verified AAB (`7bb64424…`), dragged in by the
  owner; release "45 (1.0.0)", which replaces 44; release notes on Nearby, Drive sync and memory. Play: "Available to
  internal testers", released Oct 17. Device support unchanged (12,373 phones, 6,794 tablets; the optional camera
  loses none). One warning: **download 20.2 MB, +5.23 MB on 44** (the bundled ML Kit scanner), accepted.
  **Not done:** the closed test (its own yes), TestFlight 45 status (check VALID), the owner's device check on 45.
- **Closed test ("Closed testing - Alpha"): build 45 promoted from internal and SENT FOR REVIEW (owner's yes, 17 Oct).**
  Same notes, same single size warning. Publishing overview: "Changes in review". "Last published on October 17", so
  the listing and Data safety changes appear to have cleared review already (re-check the live listing next time).

## Review — motorway flake fix (architect, 17 Oct, branch `flake-motorway-test` at `09717af`) — ACCEPTED

**Cause** (side session, `docs/flake-motorway-test.md` on the branch): a race inside one process, not state shared
between test files. A finished `StudyRun` frees the engine on its own isolate with nobody waiting, so a following
run's Load could be wiped ("engine: no session: run load first"). **It is a real app bug,** not only a test one.
**Fix:** `app/lib/pipeline.dart` keeps the pending free (`_engineFreeing`) and awaits it in `claim`, `releaseIdle`, the
release itself and `_reactivate`. Errors from the free are swallowed, so a failed free cannot block. `engine.dart` gains
a test-only `stageFreeDelay`. A new `test/release_ordering_test.dart` forces the old ordering. No print/DBG lines.
`core/` unchanged. **Side session:** 10 of 10 full suites green (372/7). **Architect re-run** in `~/dev/ssa-r45-audit`
at `09717af`: `cargo test` 88 + 13 on both slices; analyze clean; **372 passed, 7 skipped, three runs of three.**
**Not merged to main yet.** It belongs in the first Shorebird patch (Dart only) with the receiver idle timeout and the
Overture credit removal; that is the next round, and needs the owner's yes before any patch goes out.
