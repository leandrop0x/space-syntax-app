# Round 45 — brief

**Written for the coding session that implements it.** Build 44 shipped on
15 October (TestFlight 44 VALID; Mac `mac-44` published; Play closed test
approved). Round 43's record: `docs/round43-brief.md`. Target: **build 45**.
Scope: punchlist **P35** (send a study to a nearby device over local Wi-Fi)
and **P34** (pins sync between Android devices through Google Drive). No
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

## Before build 45 (architect)

- Change summary `docs/build-45-change-summary.md` for the owner's approval.
- The build-44 verification recipe changes: the AAB's permissions are now
  INTERNET, fine/coarse location and **CAMERA** (anything else: stop); the
  Mac app's entitlements gain network.server and camera; the IPA's
  Info.plist gains the local-network and camera purpose strings.
- Play Console: Data safety form updated (camera; Drive sync) and the
  privacy policy paragraph live **before** the bundle goes to any track.
