# Looser limits for a score, 2027-01-02

A score was refused when one block of it, counted at 1000 BPM, could be too much. Music is not that fast: at 125 BPM a block
spans an eighth of that, and meets an eighth of the notes. The limits that protect the time of a block are now 8 times as
high, so a score at 125 BPM meets in a block what was the limit before. Control reads are an exception: those of notes that
are held, and of effects, are made in each block at any tempo. At their new limit they take most of a block by themselves. Whether a faster one plays is left to the computer, and the
editor says when it was too slow.

Measured with that change on `b56d82df`, on WSL2 with 8 cores, in Chromium, Firefox and WebKit of Playwright and in Node 24. Safari,
other machines, a busy machine and a plugin, which renders in the host's callback, were not measured.

## Time for a block

`npm --prefix web/live run measure:blocks -- <browser> 400`. A block of 128 frames at 48 kHz has 2,667 µs. Median of three runs.

| µs for a block | Of the new limit | Chromium | Firefox | WebKit | Before |
|---|---|---:|---:|---:|---|
| `light-orbit.mini`, as written | | 85 | 99 | 83 | played |
| 117 layers, 1000 BPM | | 145 | 210 | 163 | played |
| 244 notes begin in each block, 1000 BPM | 12% of the notes | 1,506 | 2,277 | 1,896 | played |
| The same after 29 `.rev()` | 27% of the steps | 1,735 | 2,487 | 2,064 | refused |
| 250 notes begin in each block, 125 BPM | 98% of the notes | 1,468 | 2,207 | 1,878 | refused |
| 125 notes, after 24 `.rev()`, 125 BPM | 86% of the steps | 1,253 | 1,729 | 1,527 | refused |
| 1,000 notes at one moment, twice a second, 125 BPM | 98% of the notes | 199 | 259 | 193 | refused |
| 20,003 lookups, 10 notes, 1000 BPM | 71% of the lookups | 1,071 | 1,383 | 1,580 | refused |

In the shipped songs and the 117 layers, and in the 244 notes, the engine before this change took as long: 80, 138 and 1,485 µs beside 77, 132 and 1,465, one run each in
Chromium.

At 1000 BPM the same scores are too much. In Node, 2,000 notes in each block take 14.2 ms.

What does not depend on the tempo, as far as it goes. Another program was using the machine, so this is the fastest of five
runs and not a median; the slowest were up to five times as long.

| µs for a block | Of the new limit | Chromium | Firefox | WebKit |
|---|---|---:|---:|---:|
| 136 held notes that read 65,008 values | 99% of the reads | 384 | 587 | 753 |
| 125 effects that read 64,875 values | 99% of the reads | 2,960 | 4,090 | 4,286 |
| The same effects, and nothing to read | | 1,333 | 1,965 | 2,335 |
| 1,020 members, each a note that is held | 50% of the members | 499 | 743 | 686 |

So the reads of effects can take 1.6 to 2.1 ms, 61 to 80% of a block, about as much as notes at their limit, and 125 effects take half a block or more before they
read anything. Both together break off.

Played in the editor for 6 seconds, one run in each browser, with what its status says:

| | Chromium | Firefox |
|---|---|---|
| 1,000 notes at one moment, 125 BPM | no gap | no gap |
| 250 notes in each block, 125 BPM | no gap | "The sound broke off once: this computer was too slow." |
| 2,000 notes in each block, 1000 BPM | broke off 549 times | broke off 185 times |

## Scores that no limit stops in time

What is slow before a score plays does not disturb the sound, but the editor answers later. In Node 24, three at once:

| Text | Characters | Check | Compile |
|---|---:|---:|---:|
| A stack of 1,000 different phrases, plays | 23,106 | 0.24 s | 0.22 s |
| 1,000 parts, plays | 16,924 | 0.25 s | 0.14 s |
| 85,000 notes in one pattern, refused | 255,008 | 1.1 s | 1.6 s |
| 36,000 sums of a name, refused | 216,016 | 3.6 s | 0.8 s |
| 1,000 chords with `.range("C1 C8").voiceLead()`, plays | 2,296 | 1.8 s | 1.0 s |
| 900 pairs of chords with `.voiceLead()`, refused | 49,499 | 4.0 s | 2.7 s |
| Names that double 40 times, refused | 632 | 0.1 s | 16 ms |

Before the limit for a text was chosen, texts of a million characters took 3 to 12 s. It is 262,144.

- A phrase with 20 signals, each with its own period, played 64 times over, takes 11 s to draw its signals after each edit. The sound goes on meanwhile. It was refused before. There is no limit for curves, which was decided.
- One sound of 2,000 sines added up, about 8,000 calculations, takes 6.0 ms for a block at any tempo, for one note. It was refused before, and now there are gaps. That limit is of how much is read, and never said what a computer can play: the 4,096 before were about a whole block already.

## Small scores

Buffers were made for the largest score that there may be. With higher limits a score of one note took 8.8 ms to compile in place of 3.4.
They now grow with the score: 1.3 ms, and 2.0 before this change; for a stack of ten phrases with `.every`, 18 to 33 ms, and 35 to 55.

## What is still refused

- What cannot be calculated exactly: `FINEST_GRID`, `MAX_TIME`, 128 steps of a Euclidean rhythm.
- What would overflow the call stack of a browser: 128 calls and brackets, 256 levels of what is played, 512 of names.
- What grows without end, such as `let b = a + a; …`: by notes at once, notation or compiled size.
- More than 64 sounds and 64 effects that ring out after an edit: the oldest give way, and nothing is refused.
