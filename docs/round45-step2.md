# Round 45, step 2 — P34: pins and corrections between Android devices (Google Drive)

Branch `round45`, `main` merged first (`082f625`). Coder: Sonnet 5.5. No `flutter build`, no Google account
touched, no Cloud Console action, no `core/` change, version not bumped.

## The serverClientId question — answer: NOT needed for this design (read from source; unproven on a device)
`google_sign_in` 7.2.0 / `google_sign_in_android` 7.2.18. On Android, **authentication**
(`authenticate` / `attemptLightweightAuthentication`, via Credential Manager) fails with *"serverClientId
must be provided on Android"* unless it comes from `initialize(serverClientId:)` or a `google-services.json`.
**Authorisation** does not: `GoogleSignIn.instance.authorizationClient` (the no-account form) → `authorizeScopes`
→ Play services' authorization request takes only scopes and an optional account email; `serverClientId` is used
there only for offline access (`requestOfflineAccess`), which we do not ask for. So the app **only authorises,
never authenticates**: `initialize()` with no arguments, then `authorizeScopes([drive.appdata])` from the switch tap,
and `authorizationHeaders([...])` (silent) before every Drive call. Android identifies the app by package +
signing-key SHA-1 — the OAuth clients you registered. **No Web client, no client id in the code.**
Caveat, stated plainly: this is from reading the plugin's source; **the first real run on the emulator/phone
decides it.** If `authorizeScopes` throws `clientConfigurationError`/"serverClientId must be provided", that is the
stop-and-tell condition and nothing in the app needs changing but the setup.

## What the analyst sees (Android only)
Library, under the "N saved…" line: **"Sync pins with Google Drive: off"** (a cloud icon; teal when on). Tapping it
opens a dialog with the switch and the line *"Pins and corrections only - results stay on this phone. Stored in
your own Google Drive."* Turning it on asks for the Drive permission (Google's account chooser + consent); the
switch goes on only if that succeeded, otherwise a snackbar says why ("Cancelled." / "Could not sign in to Google
(code)."). Turning it off signs out and stops syncing; it deletes nothing here or in Drive. Off by default. Any
failure leaves the app working locally. iPhone/iPad/Mac show nothing new.
(There was no "Library settings" screen to add it to, so I put it in the Library page itself — your call if you
want it elsewhere, e.g. on Credits.)

## Design as built
- **The seam is now an interface** in `lib/cloud_sync.dart`: `CloudBackend { available, getAll, put,
  onRemoteChange, pollsOnForeground }`. `CloudSync.available/pull/push/onRemoteChange` and `syncStudies` keep
  their signatures; every caller (`pipeline.dart` ×3, `tutorial.dart`, `studies_screen.dart`) is unchanged.
  Prefixes (`study:`, `studyw:`, `studyr:`), the JSON, last-writer-wins and "nothing deleted by syncing" stay in
  `cloud_sync.dart`, shared by both backends. `ICloudBackend` is the old channel code moved verbatim (same method
  names, same arguments); iOS/macOS get it by default, other platforms get a no-op backend, Android gets Drive.
- **`lib/drive_sync.dart` (new):** `DriveCloudBackend` over a small `DriveFiles` interface (`ready, list, read,
  create, update` — **there is no delete method anywhere**). The real implementation, `GoogleDriveFiles`, uses
  `googleapis` Drive v3 against `spaces: appDataFolder` only, authorised by `google_sign_in`.
  - **One Drive file per study, named exactly as the iCloud key** (`study:<id>`, `studyw:<id>`, `studyr:<id>`),
    content exactly the iCloud value (a test compares it to `localStudy(...).toJson()`).
  - Fetches only files whose name starts with our prefixes; remembers each file's id/modified time/content, so a
    later pull re-reads only what changed, and a push of unchanged content sends nothing.
  - Operations run one at a time (pushes are fired un-awaited; three at once for a new study would create it
    three times — tested: 1 create).
  - If two phones race and leave twin files of one name, the newest is read and updated; the other is never
    touched or deleted.
  - One unreadable or malformed file is skipped; the rest arrive.
- **No push channel:** the Library re-syncs when it opens and when the app returns to the foreground
  (`WidgetsBindingObserver` in `studies_screen.dart`), **at most once a minute**, and straight away (forced) when
  the switch is turned on. iCloud behaviour (its own "changed" callback, no throttle) is unchanged.
- **Switch storage:** a file `<Documents>/.drive_sync` (present = on); a leading-dot name, so the Library treats it
  as a work file like `.nearby_*`.

## Files
New: `lib/drive_sync.dart`, `test/drive_sync_test.dart`. Changed: `lib/cloud_sync.dart` (backend seam),
`lib/screens/studies_screen.dart` (observer, throttle, the row + dialog), `pubspec.yaml`/`pubspec.lock`,
`macos/Flutter/GeneratedPluginRegistrant.swift` (see below). **Android manifest: unchanged** (no build allowed, so
its merged manifest is not checked — the architect's build-45 permission recipe will show whether the plugin
adds anything).

## New dependencies
`google_sign_in ^7.2.0` (with `google_sign_in_android 7.2.18`, `_ios 6.3.8`, `_platform_interface`, `_web`),
`googleapis ^17.0.0` (+ `_discoveryapis_commons`), `http ^1.6.0` (already locked; now direct, for the auth client).
Sizes not measured (no build).

## ⚠ Flag for the architect: Apple builds now link Google's sign-in code
Flutter plugins cannot be limited to one platform in `pubspec.yaml`. `google_sign_in_ios` supports iOS **and**
macOS, so `flutter pub add` registered it in `macos/Flutter/GeneratedPluginRegistrant.swift`, and the iOS and Mac
apps will now compile and link Google's iOS sign-in SDK (via Swift Package Manager; this project has no Podfile)
although no Apple code path ever calls it — the Apple behaviour is unchanged and tested. Consequences I cannot
measure without a build: a larger Mac/iOS binary, a third-party SDK (and its privacy manifest) inside the App
Store/notarized builds, and possibly an App Review question about third-party sign-in. If that is not acceptable,
the alternatives are (a) a small platform-specific plugin of our own for Android only, or (b) keeping Drive sync in
an Android-only build flavour. I did not choose; say which.

## Notes for the Data safety form / consent screen
Pins, names and corrections (locations the user chose) leave the device to the user's own Drive app-data folder,
only when the switch is on. The consent screen is still in **Testing** (only listed test users can sign in;
refresh tokens last 7 days) — it needs publishing before the owner's device check, per your step-0 note.
Turning the switch off signs out in the app; because we only authorise (never authenticate), Google's
Play-services grant for the app may remain until the user revokes it in their Google account — the app simply
stops using it. Unverified.

## Gate
- `flutter analyze`: **No issues found.**
- App suite, three full runs at `taskpolicy -b --ignore-timeouts`: **370 passed, 7 skipped, 0 failed** (9:50,
  8:14, 13:45 min). 370 = 355 + the 15 new Drive tests.
- `git diff --stat main -- core`: empty. `cargo test` not run (no `core/` change). No Android build, so no Gradle
  daemon started by me.
- `test/drive_sync_test.dart` (fake Drive; nothing real): off by default → no Drive call at all; not authorised →
  unavailable, app local; publish on phone A, arrives on phone B with pin/settings/name/corrections, no results,
  `from_cloud`; file content equals the iCloud value; last-writer-wins both ways; nothing deleted (a study
  removed locally stays in Drive and returns as a pin); samples, work folders and the held tutorial study never
  pushed (also when pushed directly); `study:`/`studyw:`/`studyr:` prefixes apart and read back; malformed,
  unreadable and foreign files skipped; twin files; concurrent pushes create once, unchanged content not re-sent;
  second pull re-reads nothing; Drive failing leaves the app local; and the Apple branch: `ICloudBackend` makes
  exactly the old `available` / `get` / `put {key,value}` channel calls, and iCloud's "changed" callback still
  fires `onRemoteChange`.

## Not covered
- `GoogleDriveFiles` (real `googleapis` calls, the auth client, paging, the consent flow) and the new Library
  row/dialog have **no automated test** — no test may touch a Google account, and I wrote no widget test for the
  dialog. They compile and analyse clean; the emulator check (debug OAuth client) is the real test.
- The paging/`modifiedTime`/media-download details follow `googleapis` v17's API as I read it; unrun.

---

# Step 2b — Google sign-in out of the Apple apps

Merged `main` first. No `flutter build`.

- **Dependency swap:** `google_sign_in` removed; `google_sign_in_android 7.2.18` and
  `google_sign_in_platform_interface 3.1.0` added (`googleapis`, `http` stay). `google_sign_in_android`'s own
  pubspec declares Android as its only platform; the interface package is pure Dart.
- **The platform interface covers it (verified in source):** `GoogleSignInPlatform.instance.init(InitParameters())`,
  then `clientAuthorizationTokensForScopes(...)` with `AuthorizationRequestDetails(scopes: [drive.appdata],
  userId: null, email: null, promptIfUnauthorized: true|false)` — `true` is the interactive consent from the
  switch tap, `false` is the silent check before every Drive call (returns null if UI would be needed). The
  token goes into an `Authorization: Bearer …` header for the `googleapis` client. Off: `clearAuthorizationToken`
  (for the token this session holds) and `signOut`. Still authorise-only, so still no `serverClientId`.
  Only `lib/drive_sync.dart`'s `GoogleDriveFiles` changed; the backend, the seam, the UI and the tests did not.
- **Proof the Apple side is clean:**
  - `macos/Flutter/GeneratedPluginRegistrant.swift` is **identical to step 3's** (`git diff ac83a59 --
    …GeneratedPluginRegistrant.swift` is empty); no `google_sign_in_ios` import or registration.
  - `.flutter-plugins-dependencies` (read with a script): plugins whose name contains "google" — **ios: none;
    macos: none; linux/windows/web: none; android: `google_sign_in_android` only.**
  - `pubspec.lock` no longer has `google_sign_in`, `_ios` or `_web`.
- **Consent screen note updated:** it is already **In production** (architect, 16 Oct), so the earlier
  "still in Testing / 7-day refresh tokens / only listed test users" caveat in step 2 no longer applies.
- **Still unproven (unchanged):** the real Android calls — now through the platform interface instead of the
  `google_sign_in` wrapper — run for the first time on the emulator/phone; if `clientAuthorizationTokensForScopes`
  reports a missing serverClientId, that is the stop-and-tell case. `GoogleDriveFiles` remains untested by the suite.

**Gate:** `flutter analyze` clean. App suite three full runs at `taskpolicy -b --ignore-timeouts`: run 1 **370
passed, 7 skipped**; run 3 **370 passed, 7 skipped**; **run 2 had one failure**, `motorway_switch_test.dart` "end to
end through the real engine toll=yes…" (*"engine: no session: run load first"*) — the known intermittent app-suite
failure you logged in the step-1 review, not touched by this change (no shared code). That file alone, three more
times: 21/21 each. So 2 of 3 full runs green plus the flake isolated, not 3 of 3; I did not hide it by re-running
until green — say if you want a fourth full run. `git diff --stat main -- core` empty. No Android build, no Gradle
daemon started by me.
