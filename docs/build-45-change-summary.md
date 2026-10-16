# Build 45 change summary — for your approval

For your review before anything is built or uploaded. This summary does not authorise a build; it is the
plain-language account the standing rule asks for first. **16 October 2026**, written after round 45's steps 0,
1, 1b, 2, 2b and 3, each reviewed and accepted by the architect (`docs/round45-brief.md`, branch `round45` at
`3669b9b`). Build 44 is out on every platform. This covers what is new since then.

**Nothing of build 45 has been built or run on a device yet.** It was tested on the Mac mini: the engine's tests
(88 + 13, on both Mac slices, unchanged because **the engine is not touched this round**) and the app's test
suite (370 passing, 7 skipped). The Wi-Fi transfer was tested on the Mac itself, with both ends on one machine;
the Drive sync was tested against a stand-in for Drive. The device check after the build is the real test.

---

## 1. Send a study to a nearby device over Wi-Fi (P35), on every platform

- **Library → Send to another device** now offers **Share…** (as before) or **Nearby (same Wi-Fi)**. Nearby
  shows a QR code and a short typed code. On the other device, **Library → Receive** scans it (or you type the
  code) and the finished study arrives with its results, with no re-run and no internet. It works between
  Android, iPhone, iPad and Mac in every direction, over shared Wi-Fi or a phone hotspot.
- **Safety:** the link works once, for one download, and expires after 10 minutes or when you press Stop.
  It works only on the local network; the receiver refuses internet addresses and redirects. The file is checked
  (size, and a fingerprint from the QR) before it is imported.
- **Large studies:** importing no longer loads the whole file into memory. Measured on the Mac with a 200 MB
  study: 1,143 MB peak before, 182 MB now. This also helps the old share-sheet import.
- **New permissions (one prompt each, the first time):** **camera**, to scan the QR, on every platform;
  **local network**, on iPhone and iPad. On Android, a "network state" permission comes with Google's scanner
  library (no prompt). The Mac app gains the camera and "accept connections" entitlements. On a Mac without a
  camera, type the code instead.

## 2. Pins sync between Android phones through Google Drive (P34)

- **Library → "Sync pins with Google Drive"**, Android only, **off by default**. When it is on, pins, names
  and corrections go to a hidden folder in **the user's own Google Drive**, and their other Android phones
  pick them up when the Library opens. **Results never sync**; send those with Nearby.
- The app **cannot delete** anything in Drive, and turning the switch off deletes nothing.
- iPhone, iPad and Mac keep iCloud exactly as before. Google's sign-in code is in the Android app only; the
  Apple apps are byte-for-byte unchanged by this.
- Behind it (set up on 16 Oct with you): the Google project "SpaceSyntaxApp" under your account. The sign-in
  screen shows **spacesyntaxapp-support@googlegroups.com**, never your Gmail. It is live ("In production").

## 3. Android updates over the air (Shorebird)

- The Android Play bundle is built with **Shorebird**, so this build becomes the base for later over-the-air
  updates. Fixes to screens and logic can then reach phones without a Play release; changes to the engine,
  permissions or libraries still need one.
- Each over-the-air update is its own yes from you, goes to a test channel first, and is checked on a phone
  before it reaches everyone.
- iPhone, iPad and Mac are unchanged (Android only, as you asked).

---

## What your yes covers

Merge `round45` into `main`; set the version to `1.0.0+45`; build the iOS IPA, the Mac app and DMG (notarized
and stapled), the Android Play bundle and a test APK. Everything runs at background priority, with Gradle's daemon off. **The Android
build is uploaded to Shorebird as release 1.0.0+45**; that is part of building it with Shorebird, and a
version can be released there only once. Then I verify every file as usual: signer and permissions, engine
exports, the Mac app launch-checked (I'll tell you first). I also measure the app size against 44.

## Not covered (each needs its own yes, later)

- The TestFlight upload, publishing `mac-45` / `mac-latest.json`, and anything in Play Console.
- **Before the Android bundle goes to any Play track:** the **privacy policy** gets a paragraph on Drive sync,
  the camera and the update check, and the **Data safety form** is updated. I'll draft both for you first, after
  checking on a test phone what the scanner and Shorebird's update check send.
- Any over-the-air patch.

## Open, not blocking

- The occasional motorway-test failure (seen since round 43, never in new code) now gives a real clue. I propose
  fixing it in its own session.
- Your device check of 44 (grey NAIN streets, atlas foreground pages, Android→Android transfer) can be done on
  45 instead.
