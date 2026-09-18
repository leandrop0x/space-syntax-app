# Measuring background analysis on your iPhone and iPad (build 38)

**What this is for.** §8 (docs/ux-round-2026-09-18.md) added the plumbing that
asks iOS to keep an analysis running after you leave the app — but it has
never actually run on a device. This is the first real measurement. No result
is "wrong": we're finding out what actually happens, not confirming a guess.

**What you'll need.** Build 38 on TestFlight, on both your iPhone and your
iPad, one after the other (they'll very likely behave differently). Battery
above ~50% is worth starting from, since we're also watching battery cost.

## Pick two studies

On the pin screen, watch the segment-count estimate as you set the radius:

- **Small**: something that estimates around **30,000 segments**.
- **Large**: something that estimates around **200,000 segments**.

Any locations are fine — this is about the engine's behaviour under load, not
the place. Reusing a study you've already run once (so you know roughly how
long stage 3 normally takes on this device, screen-on) is useful context but
not required.

## For each study

1. Start the run. Let it reach stage 3 ("Analyse") — the background request is
   only made once that stage begins, not before.
2. Note the time, and your **battery %** (Settings → Battery, or swipe down
   for Control Center).
3. **Background the app** — press Home / swipe to another app. **Do not**
   swipe it away in the app switcher; that force-quits it, which is a
   different (and uninteresting) case from what §8 is for.
4. Watch for the system's own progress indicator — Dynamic Island or the Lock
   Screen — showing SpaceSyntaxApp still working. Note **how long it stays
   visible** before it disappears (that's iOS ending the leg, not necessarily
   the study finishing).
5. Leave the phone alone for a few minutes at a time and check back — you
   don't need to watch continuously. Each time you check, either look at the
   Dynamic Island/Lock Screen indicator, or open the app: the **Studies**
   list shows the study's state — "Running now" if it's still going, or
   "Interrupted — N% done, saved H:MM" once a leg has ended. **Note the time
   and what it says, each time you check.**
6. Once it stops for good (or once you've seen enough — an hour is plenty),
   note: total time backgrounded, final % reached, and **battery %** again.
7. **Repeat once with the phone genuinely locked** (not just backgrounded —
   actually press the side button so the screen locks), for at least one of
   the two studies. Apple's own engineers have confirmed a bug where a locked
   device pauses the task rather than continuing it (unlocking resumes it) —
   we want to see whether that's what you experience too, and it isn't this
   app's bug if so.

## What to send back

For each run: the study size, device, start time, battery at start, each
"checked at H:MM, indicator/app said X" note, when it finally stopped, final
%, and battery at the end. A few photos of the Dynamic Island/Lock Screen
indicator are genuinely useful. If something felt hot or the phone felt like
it was throttling, say so.

## One limitation, honestly

Build 38 has no separate log file recording exact leg start/stop times — what
you observe on screen (the Studies list line, the system indicator) *is* the
record. That's enough for a first real answer. If we want tighter data later
(exact leg boundaries, why each leg ended), that's a small, separate addition
worth its own TestFlight build — tell me if you want it after seeing these
first results.
