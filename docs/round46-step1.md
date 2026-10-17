# Round 46 — step 1 report (coder, 17 Oct 2026)

Branch `round46` (from `main` b4731c7). Two changes, no version bump (still 1.0.0+45).

1. `app/android/app/src/main/AndroidManifest.xml`: added `xmlns:tools` and
   `<uses-permission … USE_BIOMETRIC / USE_FINGERPRINT tools:node="remove" />`.
2. `app/lib/screens/credits_screen.dart`: first sentence of the engine entry is now
   "A port, in Rust, of depthmapX's tulip-1024 angular segment analysis (salalib, GPLv3) on OpenStreetMap road-centre lines."
   The rest of the entry is unchanged.

## Gate
- `git diff --stat main -- core app/ios app/macos app/pubspec.yaml app/pubspec.lock`: empty.
- `flutter analyze` (3.47.1): no issues.
- App suite under Shorebird Flutter 3.47.7: 374 passed, 7 skipped, all passed.
- App suite under ~/dev/flutter 3.47.1: 374 passed, 7 skipped, all passed. (Run one at a time, `taskpolicy -b`, `--ignore-timeouts`.)
- One debug APK (`taskpolicy -b flutter build apk --debug`, daemon off, not installed). `aapt2 dump permissions`:
  INTERNET, ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, CAMERA, ACCESS_NETWORK_STATE, and the app's own
  `dev.leandrop0x.foreground.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` (declared and used). Nothing else; no
  USE_BIOMETRIC or USE_FINGERPRINT. Matches the expected list exactly.
- No Gradle or Kotlin daemon left running afterwards.

Misses/notes: the debug APK is a debug merge; the release manifest merge is what the architect should re-check on the AAB.
Test logs were written to /tmp by mistake rather than the scratchpad (harmless).
