# Build 45 — privacy policy and Play Data safety: DRAFT for the owner

Architect, 17 October 2026. **A draft only. Nothing is published or changed in Play Console.** Each of the two
steps needs your yes: publishing the policy (`ss-extracts`), then the Data safety form. Facts come from Google's
ML Kit data-disclosure page, Shorebird's FAQ, and Play's definitions (sources at the end), and from what build 45
actually contains (verified 16 Oct).

**Why this is needed:** build 45 adds four things that send data or touch the device in new ways:

1. **The QR scanner (Google ML Kit).** It reads the code on the device. Google's library also sends Google some
   diagnostics: device model and OS, the app's package and version, and speed figures.
2. **Shorebird's update check.** At launch the Android app asks Shorebird whether an update exists. It sends the
   app id, the version, the platform, the current patch number and a random install number.
3. **Drive sync.** Optional. Pins, names and corrections go to the user's own Google Drive.
4. **Nearby transfer.** The local network only; nothing goes to the internet.

---

## Part 1 — privacy policy changes (the live file is `ss-extracts/privacy-policy.md`)

**1a. Replace the "short version" line** (it says "no analytics", which is no longer exact):

> **The short version: no accounts, no advertising, no tracking, and we run no servers. Your studies stay on your
> device unless you send or sync them yourself. Two parts of the Android app, its update check and its QR-code
> scanner, send the technical details described below to their makers.**

**1b. Add three bullets to "What leaves your device"** (after the Mac update check):

> - **The Android app's update check (Shorebird).** When the Android app starts, it asks Shorebird, the service
>   that delivers its updates, whether a newer version exists. It sends the app's identifier and version, the
>   phone's platform and processor type, the update it currently has, and a random install number that Shorebird
>   uses to count installations. It sends nothing about you, your location or your studies.
> - **The QR-code scanner (Google ML Kit), when you receive a study by scanning.** The code is read on the device;
>   the camera picture never leaves it. Google's scanning component sends Google technical diagnostics: the
>   device's make, model and OS version, the app's name and version, and how fast scanning ran. Google says it
>   does not pass this to third parties. On iPhone, iPad and Mac, scanning uses Apple's built-in vision and sends
>   nothing.
> - **Google Drive, only if you turn on "Sync pins with Google Drive"** (Android). See "Sync between your own
>   devices".

**1c. Replace the table** with:

> | | Android | iPhone / iPad | Mac |
> |---|---|---|---|
> | Map and street data (GitHub extracts, Overpass) | yes | yes | yes |
> | Satellite imagery (Esri) | yes | yes | yes |
> | Apple map search (only when you type) | no | yes | yes |
> | Sync of a study's setup | Google Drive, if you turn it on | iCloud, if you use iCloud | iCloud, if you use iCloud |
> | Update check | Shorebird, at launch | no (App Store / TestFlight) | GitHub, daily |
> | QR scanner diagnostics (only when you scan) | Google ML Kit | no | no |
> | Nearby transfer | local network only | local network only | local network only |

**1d. Replace "Sync between your own devices"** with:

> On Apple devices, the app can copy a study's *setup* — its pin, radii, name and your manual corrections, around
> two kilobytes — through your own private iCloud account. On Android, if you turn on **Sync pins with Google
> Drive** (off unless you turn it on), the same setup is kept in a hidden app folder in **your own Google Drive**,
> which only this app can read. The app asks Google for access to that folder alone, not to your other files.
> In both cases the data sits in your account, not with us, and we cannot see it. Results are never synced.
> Turning sync off stops it and deletes nothing. To remove the copies, delete the app's hidden data in Google
> Drive (Settings → Manage apps → SpaceSyntaxApp → Delete hidden app data) or in iCloud settings. iCloud and Google
> Drive do not sync with each other.

**1e. Add a section "Sending a study to a nearby device":**

> *Send to another device → Nearby* sends a finished study straight to your other device over the same Wi-Fi or a
> phone hotspot. It never goes over the internet, and nothing passes through us or anyone else. The sending device
> shows a code that works once, for one download, for at most ten minutes; the receiving device refuses anything
> not on the local network. The camera is used only to read that code, on the device. iPhone and iPad ask once
> for permission to use the local network.

**1f.** Update the date line, and in "What the app does with your location" add after the first paragraph: *"If you
turn on Drive sync, a study's pin — a place you chose on the map — is kept in your own Google Drive, as above."*

---

## Part 2 — Play Data safety form changes

Today's form declares: **Location (approximate, precise) — collected, not shared, app functionality, ephemeral,
not linked.** Changes:

| Data type (Play's name) | Collected? | Shared? | Optional? | Purpose | Ephemeral? | Why |
|---|---|---|---|---|---|---|
| Location → Approximate, Precise | yes (unchanged) | no | yes | App functionality | **untick ephemeral** | a synced pin is kept in the user's Drive |
| App activity → Other user-generated content | **yes (new)** | no | **yes** (sync is off by default) | App functionality | no | pins, names, corrections synced to the user's own Drive |
| App info and performance → Diagnostics | **yes (new)** | no | no | Analytics | no | ML Kit's device, app and speed diagnostics |
| Device or other IDs | **yes (new)** | no | no | App functionality | no | Shorebird's random install number |

- **Shared: no throughout.** Google (ML Kit, Drive) and Shorebird process data to provide the feature; Play treats
  service providers and user-initiated transfers as not "sharing".
- **Linked to the user's identity: no** for all.
- **Encrypted in transit: yes** (all HTTPS; the Nearby transfer stays on the local network and is not "collection").
- **Users can request deletion:** yes. Drive data is deletable by the user in Google Drive; we hold nothing.
- **Camera:** not declared as data. The images are processed on the device and never leave it.
- **Permissions Play will list:** camera, network state, and **biometric and fingerprint**, added by Google's
  sign-in library and unused. Removing them is planned for build 46.

**Two judgement calls I made (conservative):**

1. **Drive sync declared as "collected", although we never receive it.** Play defines collection as data leaving
   the device. Declaring it can't be held against us; leaving it out could be.
2. **ML Kit's diagnostics declared as "collected, Analytics, not shared".** Google's page does not say what to
   declare, and one developer has asked whether it counts as sharing, so far unanswered.

---

## The order, after your yes

1. Publish the policy (`ss-extracts`); I fetch it back and check it.
2. Update the Data safety form in Play Console (Chrome; I'll show you the summary before submitting).
3. Only then put the build-45 bundle on internal testing, then the closed test. Each is its own yes.

Sources: https://developers.google.com/ml-kit/android-data-disclosure · https://docs.shorebird.dev/code-push/faq/ ·
https://support.google.com/googleplay/android-developer/answer/10787469 ·
https://developer.android.com/guide/topics/data/collect-share
