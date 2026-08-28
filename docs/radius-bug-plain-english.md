#TITLE What the radius bug was, in plain English

#AUTHOR SpaceSyntaxApp — engine note
#AFFIL 23 August 2026 · written for a non-technical reader

## The short version

The app was measuring "what is nearby" the wrong way. It has been fixed, and the fix shipped as build 25.

Your **published research is not affected** — you ran all of it through depthmapX itself, which has always done this correctly. The wrong numbers only ever existed inside our own app, and only in builds before 25.

The rest of this note explains what went wrong, and why it happened to matter most for the kind of work you do.

## The bug, in one picture

Imagine asking: *which shops are within a ten-minute walk of my house?*

There are two ways to answer that, and they sound identical until you try them.

- **What our app was doing.** Find the simplest, straightest route to every shop in the city. Then keep the ones whose straight route takes under ten minutes.
- **What depthmapX does.** Only consider walks that stay under ten minutes, and see which shops you can reach at all.

Now think of a sari-sari store directly behind your house. The *straight* route to it goes out your village gate, down the main road, around, and back in through the other gate — twenty-five minutes. But there is a little side lane: four minutes, and you are there.

Our app looked at the straight twenty-five-minute route and said **"too far, does not count."** depthmapX takes the side lane and counts it.

#FIGURE figsimple.png The same two points, two answers. Our app only ever considered the straightest route, so at a ten-minute radius it decided the store was out of range. depthmapX asks a different question — what can I reach without ever walking more than ten minutes — and finds the lane.

## Why it hit villages hardest

That side-lane situation is what a gated village *is*. Winding roads, cul-de-sacs, loops, one way in and one way out. The straight way round is always long; the short way is always crooked.

On EDSA, or any main road, the straight route and the short route are the same road. So the bug barely touched them.

This is the part that answers the question you asked. The error was not spread evenly across the city — it was concentrated in exactly the residential fabric your research is about:

#TABLE Where the fix changed the answer most (Alabang, 2,870 streets analysed)
Kind of street | Locally-central streets that changed identity
Inside the residential fabric (background network) | more than 1 in 4
Main roads and through routes (foreground network) | about 1 in 6

Of the streets our app would have picked out as locally central *inside* the villages, more than a quarter were the wrong streets.

## What this means for your research

**Nothing you have published is affected.** Your dissertation, all three 13SSS papers and the Siam Society article were analysed with depthmapX — it is named 337 times in the dissertation alone. depthmapX has been asking the right question the whole time.

What the table above describes is what *our app* would have got wrong, had it been used for that work. It was not.

But it is worth knowing, because the Yellowfield method — using small-radius analysis to find hidden local centres inside gated villages, and picking retrofit sites from them — is precisely the operation that sits in the worst row of that table. Any home-made tool used for that job needs to be checked at a small radius before its site selection means anything. That is now the main argument of the symposium paper.

Two things are worth separating clearly, because they are easy to run together:

- **The retrofit is a claim about real streets.** Gated fabric suppresses local centrality; selective pedestrian opening could release it. That claim stands.
- **The radius error was a fault in a measuring instrument.** A retrofit cannot fix a broken instrument, and a broken instrument does not refute a retrofit.

They met at one point only: the fault was worst on the measurement the retrofit argument depends on.

## And one piece of good news

The corrected version separates main roads from side streets slightly *better* than the old one did. The gap between the foreground and background networks widened a little, whilst the overall spread stayed the same. So the foreground filter in the app is now a touch sharper than it was, not blurrier.

## The whole thing in one sentence

We were measuring "nearby" by the straightest road rather than the shortest walk, and that mistake is worst in exactly the winding residential streets your research is about — but only our app made it, never depthmapX, so your published work is untouched.
