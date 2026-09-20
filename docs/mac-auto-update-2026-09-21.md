# The Mac app tells you when it is out of date — design, 21 September 2026

**Owner, 21 Sep:** *"i want the mac app to update automatically - whichever way
is most efficient"*, and *"pls include it into this"* (build 40). Punchlist P22.

## What exists today

Nothing. The app has **no self-update path of any kind** — no version check, no
Sparkle, no feed. `ss-extracts` appears in the app exactly once
(`app/lib/extracts.dart:10`) and only to download pre-built map cells by fixed
tag. Publishing a new DMG therefore changes the download link and nothing else:
everyone already running build 38 keeps running build 38 until they happen to
go and fetch it. **iPhone and iPad are not affected** — TestFlight and the App
Store already update those, so this is a Mac-only problem.

## The decision: a manifest the app checks, not Sparkle

**Sparkle is the standard answer and it is the wrong one for this week.** It
would need a new EdDSA signing key, embedded in a Flutter macOS app that has no
Podfile, with entitlement and XPC work and a full re-notarisation — and the
benefit over what is designed below is only that the install happens without a
drag. This project has already lost one signing key and burned another; adding
a third secret to manage on the morning of a ship is a poor trade. It stays on
the punchlist as a later option if the owner wants true silent install.

**What ships instead:** the app asks a small file whether a newer build exists,
and if so says so plainly and offers the download.

- **A manifest at a fixed address.** `mac-latest.json`, published as an asset
  on a fixed tag `mac-latest` on the public `ss-extracts` repo — the same URL
  shape the app already uses for cells, so no new host, no GitHub API call and
  no rate limit. Contents: `build` (integer, e.g. 40), `short` ("1.0.0"), `url`
  (the DMG's own download URL), `sha256`, and a one-line `notes`.
  *Not* `releases/latest`: that flag currently sits on `mac-38`, but the next
  map-cell release would steal it and the app would read the wrong thing.
- **The app reads its own build number** from the `Info.plist` beside
  `Platform.resolvedExecutable` — no new package, no `package_info_plus`.
- **When.** On launch, macOS only, at most once in 24 hours, never blocking a
  screen, and **silent on any failure** — offline is the normal case in the
  field and must never produce an error.
- **What the analyst sees.** A dismissible banner on the Library screen: the
  new build number, the one-line note, a *Download* button that opens the URL
  (`Process.run('open', [url])` — dart:io, no `url_launcher`), and *Skip this
  build*, remembered.
- **What it never does: download and replace itself.** Writing into
  `/Applications` needs privileges this app does not have and should not ask
  for, and a self-replace that fails half way destroys a working install. The
  DMG is downloaded by the person, in the browser, as now.
- **Publishing gains one step**, after the DMG is up: upload `mac-latest.json`
  to the `mac-latest` tag, with a `sha256` that **equals the published asset's
  own digest** — checked with the existing `gh release view --json assets` rule
  in the handoff, not asserted.

## Tests (all offline)

Own-version read; a manifest with a higher / equal / lower build; a manifest
that is truncated, mistyped or has a `build` that is not a number (ignored, no
banner, no crash); no network (silent); *Skip this build* suppressing only that
build and not the next one; the 24-hour throttle.

## What including this in build 40 costs

The Mac app and the iOS archive are **rebuilt and re-gated** — the Dart change
is in shared code, and both are already built. The change summary is rewritten
and goes back to the owner for approval before anything is signed or uploaded.
That is the price of having build 40 be the last build anyone has to find by
hand; from 40 onward the app says so itself.
