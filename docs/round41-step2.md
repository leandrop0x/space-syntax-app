# Round 41 — step 2: report

**Branch `round41`**, continuing from the accepted steps 0–1 (`2d87569`).
Brief: `docs/review-round-2026-09-24.md` (note 3, P24), plus the architect's
two additions (the Onboarding page, `oracle-run.sh`). Written 24 September
2026 by the coder window. Nothing was built, installed, uploaded or published.
The app GUI was never opened. The Swift was typechecked, not built. Nothing was
published, including the privacy policy.

| commit | what |
|---|---|
| `c1abada` | `oracle-run.sh`: optional variant argument |
| `69571da` | Onboarding scrolls on a phone; its test back at 390×844 |
| `4aad0d1` | P24 search (on the device, then Apple) and the privacy policy |
| (this report) | |

---

## 1. Where the privacy policy is published: nowhere I can find

The brief asks for the URL where the policy is published for the App Store
listing. **There isn't one.**

- **App Store Connect.** I read the app's record with the stored API key
  (read-only calls; nothing written):
  - app `6803673650` "SpaceSyntaxApp";
  - one app-info record, state `PREPARE_FOR_SUBMISSION`;
  - its `en-US` localization has `privacyPolicyUrl = null` and
    `privacyChoicesUrl = null`.

  The app has only been distributed through TestFlight and has never been
  submitted for App Store review, so no policy URL has been set.
- **GitHub.** None of the owner's 8 repositories has a GitHub Pages site (all
  return 404). The two public ones (`ss-extracts`, `placewright-releases`)
  contain no privacy file.
- **The repo.** `docs/play/listing.md` gives the URL only as "wherever
  `privacy-policy.md` in this folder ends up". `HANDOFF.md` (~line 1040)
  lists hosting it as still to do for the Play listing.

So the text in `docs/play/privacy-policy.md` is the only copy, and it is not
published anywhere I can find. The Google Play Console I cannot see from
here. Choosing where to host it, and entering the URL in App Store Connect,
are the owner's calls; I did neither.

## 2. P24 — search

### On the device, first and always (`lib/place_index.dart`)

- **Sources.** Every downloaded region's cells (`regions/*/c*.json.gz`) and
  the cached study map (`Documents/extract.json`). Nothing goes over the
  network.
- **What counts.**
  - Only named ways are kept; unnamed ones are ignored.
  - Named square relations (the walkable squares, stored as multipolygon
    relations) are kept too, placed at the middle node of their first member
    way.
  - A result is a **square** when OSM says `place=square` or `area=yes`, when
    it is a closed pedestrian way, or when it is a square relation. Everything
    else is a **street**.
- **Memory.** This decided the design, so I measured it first. Decoding the
  owner's 121 MB cached extract with Dart's own JSON decoder peaks at
  **1.1 GB** (on the mini). The index instead uses a small byte-level scanner
  that reads the file in three passes (named ways; the ways squares are made
  of; the nodes those need) and builds no map objects.

  Measured with the owner's own data, read-only (scan functions run directly,
  nothing written into the app container):

  | source | named pieces | places | time | peak memory |
  |---|---|---|---|---|
  | cached extract (London, 121 MB) | 107,407 | 31,028 (277 squares) | 1.2 s | 381 MB |
  | Paris region (30 cells) | 96,134 | 31,880 (1,059 squares) | 1.6 s | 281 MB |
  | London region (28 cells) | 109,513 | 31,035 (277 squares) | 1.4 s | 275 MB |

  The peak is the whole Dart process, including the file's own bytes. A single
  query takes 2–8 ms over about 31,000 places.
- **Places, not pieces.** A street is mapped as many ways. Pieces with the
  same name (compared ignoring case and accents) within **1 km** of each other
  become one place, pinned to the piece nearest the group's middle, so a
  result lands on the street itself. "Trafalgar Square" is 28 mapped pieces in
  cell c5150_-15; it is one result. Two "Abbey Road"s in different parts of
  London stay two.
- **Saved once.** Each region's result is saved as `regions/<id>/names.idx.json`
  and the extract's as `Documents/extract.names.json`. Each saved file records
  the names, sizes and times of the files it was built from, and is scanned
  again only when one of those changes (a cell added, resumed or topped up
  with squares, or a new study map). Checked safe:
  - study transfer only copies files inside a study's folder;
  - region listing and "cells on disk" count only `.json.gz` files;
  - deleting a region deletes its folder, index included.
- **Loaded only when used.** The index is read the first time the analyst
  taps into the search field, not when the screen opens. It loads on a
  background thread. The first scan costs seconds and a few hundred MB, which
  a phone should not spend on a search nobody asked for, possibly beside a
  running analysis.
- **Duplicates.** The same place found in a region and in the study map is
  listed once, under the region's name.
- **Ranking.**
  1. The whole name exactly.
  2. Names that start with what was typed.
  3. Names where every typed word starts a word.
  4. Names that merely contain it.

  Within each group, places nearer the map come first, then shorter names.
  Accents and punctuation are ignored ("rue de l eglise" finds "Rue de
  l'Église"). One letter finds nothing. At most 12 results.
- **Examples** on the owner's data: "oxford street" (London region) gives
  Oxford Street twice, the two stretches more than 1 km apart, then New Oxford
  Street. "champs elysees" (Paris) finds Avenue des Champs-Élysées and the
  Rond-Point, shown as a square.

### Apple's map search, below it (both Runner files, `lib/apple_search.dart`)

- **What was added.** One class, `PlaceSearchChannel`, identical in
  `ios/Runner/AppDelegate.swift` and `macos/Runner/MainFlutterWindow.swift`,
  on channel `dev.leandrop0x.foreground/search`:
  - `available` answers true.
  - `complete` returns `MKLocalSearchCompleter` suggestions (addresses and
    points of interest; at most 8), biased to a 50 km area around the map
    centre.
  - `resolve` turns one suggestion into a coordinate with `MKLocalSearch`. On
    iOS 26 and macOS 26 or newer it reads `MKMapItem.location`; before that,
    `placemark`.
  - A newer query answers the older one with an empty list, and after 6 s
    with no reply the answer is empty, so the Dart side never hangs.
- **Typecheck, not build.** Same method as the walkable coder:
  - iOS: `xcrun --sdk iphoneos swiftc -typecheck -target arm64-apple-ios15.0`
    against the local Flutter SDK's `Flutter.framework`, with a two-line stub
    for `GeneratedPluginRegistrant`.
  - macOS: `xcrun --sdk macosx swiftc -typecheck -target arm64-apple-macos12.0`
    against `FlutterMacOS.framework`, with a stub for
    `RegisterGeneratedPlugins`.
  - SDKs: iOS 27.0 and macOS 27.0, both on this machine. Deployment targets
    are the project's own (iOS 15.0, macOS 12.0).
  - **Both exit 0, with no errors and no warnings.**
- **Permissions.** No Info.plist or entitlement change was needed. MapKit
  search needs no location permission, and the Mac sandbox already allows
  outgoing network (`com.apple.security.network.client`).
- **Not verified: Apple's live answers.** Nothing was built or run, so the
  channel has never talked to Apple. The Dart side is tested against a
  simulated channel.
- **When the section is absent.** It is shown only on iOS or macOS **and**
  when the channel answers. On Android the channel is never even called. With
  the channel missing, the section is simply not there: no error, and no
  other service used instead.
- **When anything is sent.** Only once the analyst has typed at least two
  letters and paused (350 ms). What goes to Apple is the text and the map's
  centre and span. Tests check that exactly those four keys are sent, and
  nothing before two letters.

### The field (`lib/screens/place_search_field.dart`)

- **Where it sits.**
  - Pin screen: under the heading, above the map on the phone, and in the
    rail on a wide screen.
  - Region download: above the map on the phone, and at the top of the side
    panel on a wide screen.
- **Labels.** Results open under the field in two labelled sections, always in
  this order:
  - **ON THIS DEVICE** — "from your downloaded maps - nothing leaves the
    device". Each row shows a street or square icon, the name, and the source
    (the region's name, or "last study map").
  - **APPLE MAPS** — "what you type here is sent to Apple". Each row shows
    Apple's title and subtitle.
- **Picking a result.**
  - On the Pin screen: fills the coordinate fields and moves the crosshair
    (the same path as "use my location").
  - On Region download: moves the area's centre.

### Privacy policy (`docs/play/privacy-policy.md`, dated 24 September 2026)

Two items added to "What leaves your device":
- **Apple's map search, only if you type in the search field** (iPhone, iPad,
  Mac). What you type, *together with the area the map is showing*, is sent.
  On-device names are never sent, nothing goes unless you type, and Android
  has none.
- **The Mac app's update check**: once a day at most, a small file on GitHub,
  and nothing about you or your studies is sent. Checked against
  `mac_update.dart`: one GET of `ss-extracts/releases/.../mac-latest.json`,
  throttled to 24 hours.

**One deviation for accuracy.** The brief's sentence says only "search text".
But Apple's suggestions are biased to the map's area, so that area is sent
too, and the policy says so. I also widened the existing sentence about map
areas to cover search. With both items listed, "Nothing else leaves the
device" is true again.

`study_names.dart`'s header gave "the privacy policy says location never
leaves the device" as its reason. The policy never said that. The comment now
gives the real reason: a suggested name is made without the analyst asking,
so nothing may be sent. The rule itself, never a geocoder for names, is
unchanged.

## 3. Onboarding scrolls (phone)

The phone page now sits in a scroll view whose content is at least the
screen's height, with the Spacers inside it:
- **Where there is room** it looks as before: text centred, button at the
  foot.
- **Where there is not** it scrolls instead of overflowing.

`wide_layouts_test`'s phone case is back at **390×844**. It checks the page
lays out without overflow, that it really scrolls (the scrollable length is
greater than 0) and that the button can be scrolled into view. A new case at
390×1600 checks the look is kept when there is room: nothing to scroll, the
button at the foot, and the headline pushed down by the Spacer above it. The
wide layout is unchanged.

## 4. `oracle-run.sh` variant

`tools/oracle-run.sh <extract> <lat> <lon> <study_m> [radius] [variant]`. The
variant is passed to `ss-cli` as `--variant`, and the comparison reads
`results_<variant>.csv`. The default is `vehicular`, so every existing call
behaves as before. Anything other than `vehicular` or `pedestrian` is refused
(exit 1, checked with `walkable`).

| run | segments | NC | TD max rel err | CH max rel err | Spearman | verdict |
|---|---|---|---|---|---|---|
| Venice R800, `pedestrian` | 16,902 (all matched) | exact | 6.400e-05 | 0 | 1.000000000 | **ACCEPTED** |
| Venice R800, no variant given (vehicular) | 695 (all matched) | exact | 6.400e-05 | 0 | 1.000000000 | **ACCEPTED** |

The walkable run reproduces step 0's figures exactly, including the 1
isolated segment skipped. Pin 45.4371, 12.3326, study area 1,200 m.

---

## Checks

- `flutter analyze`: **No issues found.**
- `flutter test` × 3: **184 passed, 7 skipped, 0 failed**, all three runs.
  That is step 1's 165, plus 18 in `place_search_test.dart`, plus 1 new
  Onboarding case. The same 7 skip.
- Engine `cargo test --release`: **81 + 13 passed**.
- `git diff main -- core/ app/pubspec.yaml`: **empty**. `core/ss-core` was not
  touched, `analyze.rs` is 0 lines against `main`, and the version is still
  `1.0.0+40`.
- Swift: both Runner files typecheck clean against the real SDKs (above).

**Tests added (`test/place_search_test.dart`, 18):**
- **The scanner, on a real cell.** The fixture is a real 250 m cut of London's
  c5150_-15 around Trafalgar Square: 662 ways, 205 of them named, 41 KB, ODbL,
  credited in the file. Checks: it finds Trafalgar Square on the square, and
  it keeps exactly the named ways (the count equals a full decode's).
- **The scanner, on hand-made maps.** Unnamed ways ignored, the middle node,
  the three kinds of square, a relation placed through its member way, an
  escaped name, and the file's key order not mattering.
- **Places and ranking.** Clustering (1 km), the ranking order, accent
  folding, the two-letter minimum, nearer first.
- **The saved index.** It is written, reused (tampering with it shows up),
  rescanned when a cell changes, the same place is listed once across
  sources, and nothing on the device gives an empty index.
- **The field.**
  - Both labels, local results first, and a pick moves the map.
  - Apple's section is absent when its channel is missing, and on Android the
    channel is never called.
  - Apple's results are placed below the local ones and a pick resolves
    through the channel; exactly the text and map area are sent.
  - Nothing is sent before two letters.
  - The maps are read on first search, and only once.

`wide_layouts_test.dart` also checks that the search field is present on Pin
and Region download at all three widths.

## Not done, and things to know

- **Apple's live search has not been seen working.** That needs a build,
  which this step does not allow. The first device or Mac run should try a
  query, and check the Mac sandbox lets MapKit through.
- **The policy is not published** (section 1). The URL is the owner's choice.
- **One intermediate commit fails two tests on its own.** In `69571da`
  (Onboarding), `wide_layouts_test.dart` already includes the search-field
  checks for Pin and Region download, and the field only arrives in
  `4aad0d1`. So `69571da` checked out alone fails those two tests; the branch
  tip passes everything. I didn't rewrite history to separate them.
- **The index is read when the field is first used.** If a region finishes
  downloading while a screen is open, its names appear the next time the
  screen is opened.
- **No place names for towns or neighbourhoods.** The cells hold no place
  nodes (the brief's audit: the query is `way[highway]`). So on the device
  you find streets and squares, not "Makati". That is what Apple's section is
  for, and Android has only the local section.
- Steps 3 onward: not started. Stopped here.
