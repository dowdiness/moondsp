# What the limit for pattern work counts

The count that refuses scores is of work that no longer happens while a score plays. The other two counts under the same
number are of real work, and 3,500 of each fits in a quarter of a block.

Measured on 2027-01-01 at `90c78edc` for [#893](https://github.com/dowdiness/moondsp/issues/893), on WSL2 with 8 cores, in
Chromium 159, Firefox 159 and WebKit 27.2 of Playwright. Safari, other machines and a busy machine were not measured.

## Three counts, one number

`PLAYBACK_WORK_LIMIT`, 3,500, limits three amounts:

| In a report | Counted from | What it is |
|---|---|---|
| pattern work | the text | units of `Pat::query`, which played a score when they were measured |
| pattern lookups | the compiled score | nodes that `ScoreQuery` visits in a block |
| pattern steps | the compiled score | how often it goes through a note that was found |

The number comes from the first: 250 ns for a unit, and a third of a block
([calibration](2026-11-27-playback-admission-sequences.md)). Since `2962d58b` (2026-12-16) a score is compiled, and the engine reads
it with `ScoreQuery`. `Pat::query` still serves `scheduler/compile_steps.mbt` and the editor's drawings, which have no deadline of a block
and limits of their own.

| Score | Pattern work | Lookups met | Steps met, at most |
|---|---:|---:|---:|
| 75 layers of `s("hh*16")` with three controls | 3,350 | 525 | 300 |
| 95 of them | 4,244, refused | 665 | 380 |

The editor and the command refuse by the count from the text. The engine behind the editor does not have it: its program accepted 95 layers.
In the editor, in Chromium, 95 layers were "too large to play".

## Time for a block

`npm --prefix web/live run measure:blocks -- <browser> 800`: blocks of 128 frames at 48 kHz in a worker, as fast as they go, with their voices.
A block has 2,667 µs. Median of three runs. The two songs are at their own tempo and the others at 1000 bpm, where a block meets the most.
The limits were lifted in a copy of the sources for what they refuse: `PLAYBACK_WORK_LIMIT`, and the count of notes from the text, which counts rests too.

| µs for a block | Chromium | Firefox | WebKit | Refused today |
|---|---:|---:|---:|---|
| `light-orbit.mini` | 76 | 98 | 76 | |
| `kalimba-garden.mini` | 57 | 75 | 56 | |
| 75 layers | 101 | 137 | 107 | |
| 95 layers | 111 | 158 | 120 | pattern work |
| 117 layers | 122 | 179 | 135 | pattern work |
| 244 notes begin in each block | 1,304 | 1,924 | 1,531 | |
| The same after 29 `.rev()` | 1,513 | 2,189 | 1,684 | pattern work, and pattern steps |
| 203 lookups, 0 or 1 note | 36 | 54 | 39 | |
| 2,003 lookups, 1 note | 142 | 183 | 167 | notes at once |
| 20,003 lookups, 10 notes | 959 | 1,239 | 1,251 | notes at once |
| 200,003 lookups, 100 notes | 8,295 | 10,971 | 11,095 | notes at once |

Without its notes, reading was timed by itself in Node 24, at 1000 bpm, for about 30 scores with each kind of transform that the other limits let through.
A visit, which is a lookup or a step, took 10 to 63 ns, the most in the shipped songs. One score was outside that, with 105 ns: 244 notes and hardly a visit beside them, so it is the notes that cost. In the table a lookup of a rest takes 41 to 68 ns and a step 22 to 37 ns.
In the slowest browser a lookup takes 1.3 times as long as in Chromium. At 80 ns, 3,500 of each are 0.56 ms, 21% of a block.

A note that begins takes 5 to 8 µs, with what it sounds: 256 of them are 50 to 76% of a block. That limit came with `c6277496`
(2026-09-19), which gives no reason for 256.

Played for 5 seconds through the ring: 117 layers and 20,003 lookups missed nothing in any browser. 200,003 lookups missed 153 to 368 times, so
the test can fail. In Firefox, 244 notes missed once in three of five runs, and after 29 `.rev()` one to four times in each of four. The first is accepted today:
it is the limit of 256 notes that is near what Firefox can do.

## What the limits refuse

220 random stacks of 1 to 14 phrases, each with 1 to 9 of 16 transforms and controls, given to the command as it is and to one without the count from the text:

| Today | Without it | Scores |
|---|---|---:|
| played | played | 116 |
| pattern work | played | 34 |
| pattern work | notes at once | 69 |
| time precision | time precision | 1 |

- The engine's program, given the same texts without the editor, played and refused the same ones as the command without the count.
- No score was refused for lookups or steps. The highest that was accepted had 31% of the lookups and 78% of the steps.
- Five lines of `note("40 43 47 50")` with `.off`, `.superimpose` and `.jux` are refused today (101%). Without the count, nine are accepted and ten are not (notes at once).
- `let b = a + a; …`, 40 times, is refused without the count as with it.
- This was not tried without the count of notes from the text. That count stays needed, because it refuses a score before it is compiled, and names the line.

The 34 that would play were timed with the shipped engine in Node, 1,500 blocks at 1000 bpm. The heaviest took 275 µs for a block and 10.2 ms to compile.
The heaviest of the 116 that play today took 305 µs and 10.7 ms. Three of the 34, the heaviest, played for 5 seconds twice in Firefox and missed nothing.

## Changing a large score while it plays

Measured on 2027-01-02, after the change and after #895, which does not touch the engine: `npm --prefix web/live run measure:playback -- <browser> 6 long copies`.
"Copies" is a fast line and eight of the lines above, 227 of 256 notes at once, which was refused before. "Long" played before too.
25 edits and one run for each number, as in [the worker's record](2026-12-29-the-engine-in-a-worker.md). Busy is a worker for each of the 8 cores that never rests.

| Median, longest and misses | Chromium | Firefox | WebKit |
|---|---|---|---|
| Long | 80, 112 ms, none | 102, 128 ms, none | 96, 112 ms, none |
| Copies | 79, 109 ms, none | 89, 108 ms, none | 88, 96 ms, none |
| Long, busy | 117, 158 ms, none | 145, 185 ms, none | 136, 188 ms, none |
| Copies, busy | 82, 113 ms, none | 106, 138 ms, 1 miss | 108, 151 ms, none |

Before that the editor reads the edit, checks the limits and draws the signals. In Node 24, 50 edits, two runs: 5.8 and 5.9 ms with four such lines, 9.9 ms with eight
(at most 14.6), and 53 ms with "long" (at most 74).

The count also stood in front of the drawing of signals, which has a limit of its own, but a high one. Of texts made to be costly, in the editor's JavaScript in Node 24:

| Doubled by `a + a` | Curves | Time for each edit | Size |
|---|---:|---:|---:|
| `note("~")` with 24 signals, 256 times | 6,144 | 2.6 s | 11.2 MB |
| `note("60").slow(64)` with 24 signals, 64 times | 1,536 | 0.65 s | 2.8 MB |
| `note("60")` with 6 signals, 16 times | 96 | 37 ms | 0.2 MB |

That time is spent in a worker, not in the one that plays, but the editor knows later what an edit did. The first two were refused, so they took this only once, when the
text was opened. Nothing limits the curves yet.

Unconfirmed: whether a plugin, which renders in the host's callback, can afford the same.

## What was decided

The count from the text no longer refuses what is played. The limits for lookups, steps and notes at once stay, and so does
what an export is refused for. "Today" above is before that change.
