# Round 45, step 1 — P35: send a study to a nearby device over local Wi-Fi

Branch `round45` (from `main` a8223ae), worktree `~/dev/ssa-round45`. Coder: Sonnet 5.5.
Nothing was built for release, installed, uploaded or published. `core/` is untouched.
`pubspec.yaml` version is still `1.0.0+44`.

## What the analyst now sees
- **Library → hold a finished study → Send to another device** now opens a two-line
  choice: **Share…** (the old share sheet, unchanged code path) or **Nearby (same Wi-Fi)**.
- **Nearby** writes the bundle with the existing `writeStudyTransfer`, then shows a screen:
  study name and size, a **QR code**, a **typed code** under it, the line *"Both devices
  must be on the same Wi-Fi or hotspot"*, a progress bar that fills once the other device
  starts, and **Stop**. When the transfer completes the screen closes with "Study sent."
  With no private network it shows *"Join a Wi-Fi network or hotspot first."* and starts nothing.
- **Library header → new Receive button** (Wi-Fi icon, left of Credits, next to the
  existing Import button) opens the camera scanner, with **Type the code instead**
  beneath. It downloads with a progress bar and **Cancel**, then calls the existing
  `importFile`; the Library shows the same "Imported …" message as a picked file.

## Files
- `lib/nearby.dart` (new) — address filter, token, QR payload and typed code, the sender
  (`NearbySender`), the receiver (`receiveNearby`), `sha256Of`.
- `lib/screens/nearby_send_screen.dart`, `lib/screens/nearby_receive_screen.dart` (new).
- `lib/screens/studies_screen.dart` — the choice sheet, the Receive button, the import
  result handling split out of `_import` into `_showImport` (same behaviour), and the
  "Studies" title made `Flexible` so a fourth header button fits a 350 px-wide Library
  (in the tests' wide test font it overflowed by 48 px; on a phone the title is unchanged).
- `test/nearby_test.dart` (new, 16 tests).

## How it works, as built
- **Sender:** `HttpServer` bound to this device's own private IPv4 (Wi-Fi interface
  preferred, then hotspot, then any private one) on an ephemeral port — never `0.0.0.0`.
  Serves only `GET /<token>`. Any other path/method, any non-private source address, or a
  second request while one is running gets **404** and is logged (`debugPrint` + `refused`
  list). After **one complete download**, **Stop**, leaving the screen, or **10 minutes**
  the server closes and the bundle is deleted. The file is streamed (`openRead`), and its
  SHA-256 is also computed by streaming; neither loads the file into memory.
  An interrupted download (receiver walks away part-way) does **not** count as completed;
  the sender goes back to waiting so the person can retry before the 10 minutes end.
- **QR payload:** one line of JSON `{"v":1,"h":host,"p":port,"t":token,"s":bytes,"x":sha256hex,"n":name}`
  (name cut to 48 characters). Under 220 characters (tested) — a readable QR at phone size.
- **Typed code, e.g.** `192.168.1.23:51234 R3FG-BWRK-G7FW-89E7-62T8-5D1B-5R`
  (host:port, a space, the token in groups of 4). Any case and spacing is accepted;
  O→0 and I/L→1 are folded, so it cannot be misread. A typed code carries **no size and
  no hash**; the receiver then checks the transfer against the server's Content-Length
  (a cut-short transfer is deleted) and that `importFile` accepts the zip.
- **Receiver:** `HttpClient`. Refuses any host that is not a private/link-local IPv4
  literal (host names, IPv6, loopback, public addresses) **before opening a connection**
  (tested with a listener that records connection attempts). Streams to
  `<docs>/.nearby_<time>.zip`, then checks size and, from a QR, SHA-256. Any mismatch,
  truncation, refusal or Cancel deletes the partial file and gives a plain-language message.
  After `importFile` the temporary zip is deleted.
- **Plain HTTP, no TLS**, as the brief says.

## Deviation to approve (small)
- **The token is 26 characters of Crockford base32 (128 bits of `Random.secure()`), not
  base64url.** Reason: base64url is case-sensitive and has `-`/`_`, which cannot be read
  out or typed reliably; the typed code is made from the token and must be typeable.
  Same strength, still URL-safe. Easy to change if you prefer otherwise.
- **`crypto: ^3.0.7` was added as a direct dependency** (the brief names only `qr_flutter`
  and `mobile_scanner`). It was already in the lock file as a transitive dependency
  (pure Dart, Dart team), and SHA-256 is needed for the integrity check; I did not want
  to hand-write a hash.

## New dependencies (`pubspec.yaml` / `pubspec.lock`)
| package | version | what for | size |
|---|---|---|---|
| `qr_flutter` | 4.1.0 (pulls `qr` 3.0.2) | draw the QR | pure Dart, small |
| `mobile_scanner` | 7.4.2 | scan the QR | see Android below |
| `crypto` | 3.0.7 (already locked) | SHA-256 | none new |
`flutter pub add` also regenerated `macos/Flutter/GeneratedPluginRegistrant.swift`
(registers mobile_scanner on macOS) — expected.

## New permissions, entitlements, purpose strings
- **iOS** `Info.plist`: `NSLocalNetworkUsageDescription` and `NSCameraUsageDescription`
  with the brief's exact wording. No ATS key added (see verify findings).
- **macOS** `Release.entitlements`: `com.apple.security.device.camera` and
  `com.apple.security.network.server`. `DebugProfile.entitlements`: `device.camera`
  (it already had `network.server`). macOS `Info.plist`: `NSCameraUsageDescription`.
- **Android** `AndroidManifest.xml`: `android.permission.CAMERA` and
  `<uses-feature android.hardware.camera required="false">` (`mobile_scanner` declares
  the same two itself). The camera permission is requested by the plugin when the
  scanner opens, not at launch.

## (verify) findings
1. **Android cleartext to a LAN address** — `dart:io` sockets are not subject to the
   Android Network Security Config (that policy governs the Java HTTP stack), and the
   Dart SDK's `dart:io` has no cleartext/ATS policy code of its own (I searched
   `lib/_http` and `lib/io` in the bundled SDK for insecure/cleartext/policy: nothing).
   So I added **no** `usesCleartextTraffic` and **no** network-security config.
   **Not proven on a device or emulator** — this round's tests run on loopback. This
   is the first thing to try on the emulator/phone; if it fails, stop and report.
2. **iOS ATS** — same reasoning (Dart's sockets are not NSURLSession), so no
   `NSAllowsLocalNetworking`. Also unproven on a device. The iOS local-network prompt
   appears the first time a socket is opened on the LAN.
3. **Android scanner = bundled ML Kit** (default; `com.google.mlkit:barcode-scanning:17.3.0`),
   so no Play-services download at first scan. The plugin's README says +3–10 MB. In the
   arm64 debug APK the scanner's native library is 4.9 MB (`libbarhopper_v3.so`; 3.2 MB
   armeabi-v7a, 5.9 MB x86_64) plus ~0.9 MB of models. **This is not a before/after
   measurement** — I did not build the baseline; a release split-per-ABI AAB will show
   the real number. The unbundled option (`dev.steenbakker.mobile_scanner.useUnbundled=true`
   in `gradle.properties`) would save most of it but needs Google Play services
   to download a model on first use; I did not use it.
4. **Does ML Kit send anything off the device?** **Not verified.** Scanning is done on the
   device by the bundled model; I did not read Google's ML Kit data-disclosure page this
   round, so I make no Data-safety claim. The architect should check it before the
   Data safety form is touched.
5. **macOS/iOS scanner** uses Apple's Vision framework per the plugin's docs; not run.

## ⚠ Stop-and-look item for the build-45 recipe
I built a **debug** arm64 APK once (`flutter build apk --debug --target-platform
android-arm64`, background priority, never installed, left in the gitignored `build/`)
only to read its merged manifest. Its permissions are INTERNET, ACCESS_FINE_LOCATION,
ACCESS_COARSE_LOCATION, CAMERA — **plus `android.permission.ACCESS_NETWORK_STATE`**,
which was not in `main`'s manifest and is not mine; it arrives with the scanner's ML Kit /
Google Play services libraries (and the usual `…DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`
signature permission). The brief's build-45 recipe says "anything else: stop", so
this needs an architect decision: accept it (a normal-level, no-prompt permission) and
update the recipe, or strip it with `tools:node="remove"` in our manifest (may stop ML
Kit's own connectivity checks — unproven either way). I did **not** change anything.

## Gate
- `flutter analyze`: **No issues found.**
- App suite, three full runs at `taskpolicy -b` with `--ignore-timeouts`:
  **354 passed, 7 skipped, 0 failed** — runs 1, 2, 3 (13:11, 04:17 and 13:47 minutes).
  (An earlier first attempt had 6 failures, all one cause — my fourth header button
  overflowed the Library header by 48 px in the layout tests; fixed with `Flexible`,
  then the whole gate was re-run from scratch. The first attempt's second run was also
  discarded because I disturbed the working tree while it ran.)
- `cargo test`: not run — no `core/` change. `git diff --stat main -- core` is **empty**.
- `test/nearby_test.dart` (16 tests, loopback only, test-only flag not reachable from
  the UI — `NearbySender.startForTest` and `receiveNearby(allowLoopbackForTest:)`):
  full transfer of a real `writeStudyTransfer` bundle (3 MB `results.bin` + JSON) →
  `importFile` → every file byte-identical to the source folder; typed code works the same;
  wrong token → 404 and logged; second download after a completed one refused; timeout
  closes and deletes; Stop deletes; hash mismatch → file deleted, "damaged" message;
  size disagreeing with the code → refused; truncated transfer → partial deleted;
  Cancel on a stalled transfer → partial deleted; non-private/loopback/name/IPv6 hosts
  refused with **no connection attempt**; QR and typed codes round-trip and garbage is
  rejected; 500 tokens distinct; address-filter table (23 addresses).

## Not covered — be aware
- **No test of the screens** (no widget test of the send/receive screens or the choice
  sheet) and **nothing run on a real network, a camera, or a device**. The `sender
  refuses a non-private source address` rule is exercised only by reading the code:
  on loopback you cannot fake a public source. The production path (`NearbySender.start`,
  `localPrivateAddress`) is therefore unrun headlessly.
- `importFile` reads the whole zip into memory (existing behaviour, unchanged); for
  hundreds-of-MB bundles that is the memory ceiling on the receiver.
- The sender computes the SHA-256 before showing the QR, so a very large bundle shows
  "Preparing the study…" for a moment longer.
- Two Gradle/Kotlin daemons (pids 4743/4748, ~54 min old at the end) are running; they
  were not started by me (mine, started with the debug build, were stopped by hand —
  Gradle forked a daemon despite `-Dorg.gradle.daemon=false` in `GRADLE_OPTS`). I left
  those two alone in case they are PlaceWright's.

Step 2 (P34) not started — it waits for the architect.

---

# Step 1b (architect's review items) — done

Merged `main` (docs only) into `round45` first. No `flutter build` was run.

1. **Redirects and proxies** — `receiveNearby` now sets `findProxy = (_) => 'DIRECT'` on the
   client and `followRedirects = false`, `maxRedirects = 0` on the request; any 3xx is refused
   with *"The other device tried to send this somewhere else, so it was refused."* and nothing
   is kept. New test: a loopback server answering 301, 302 and 307 to a second loopback server
   that counts connections → each refused with that message, the second server saw **0**
   connections, no file left behind.
2. **`importFile` no longer loads the zip into memory.** `readAsBytesSync` +
   `decodeBytes` became `InputFileStream(path)` + `ZipDecoder().decodeBuffer` (API checked in
   archive 3.6.1's source; the stream is closed in a `finally`). Extraction (`_unpackStudy`, shared
   with the sample import) goes entry by entry to an `OutputFileStream`.
   **Found while checking:** archive's `writeContent` first reads the *whole entry* into
   memory, so on its own it would not have helped a bundle that is mostly one big file. The
   entry's raw stream is therefore inflated straight to disk (`Inflate.stream`, or
   `writeInputStream` for stored entries); anything else falls back to `writeContent`.
   Same checks, messages and results on every import path. **Peak memory, rough
   measure** (one 200 MB incompressible `results.bin`, separate processes, `ProcessInfo.maxRss`,
   background priority): **old path 1143 MB peak, new path 182 MB peak** (baseline 165 MB), output
   size identical. Not measured on a phone.
   Existing import tests unchanged and green; step 1's round trip (all four files byte-identical
   after send → receive → `importFile`) still passes.

**Gate:** `flutter analyze` clean. App suite three full runs at `taskpolicy -b
--ignore-timeouts`: **355 passed, 7 skipped, 0 failed** each (355 = step 1's 354 + the redirect
test). `git diff --stat main -- core` empty. No Android build this step, so no Gradle
daemons were started by me. (The two older daemons noted above are still not mine.)
