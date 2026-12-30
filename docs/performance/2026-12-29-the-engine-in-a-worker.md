# The engine in a worker

What was measured before step 3 of [Sounds in the browser editor](../plans/2026-12-29-sounds-in-the-editor.md) (#805), on WSL2 with 8 cores. These numbers chose
a design. They are not a promise about other machines.

## Four trials of where the engine runs

S has a compiler worker, an engine worker and a ring of 60 ms. T runs in the audio callback, U in one worker for everything, V far ahead with a second engine.
All were built from `67811157`. One program that belonged to none of them recorded what each sent to the speakers, in Chromium 159, Firefox 159 and WebKit 27.2 of Playwright.
Ranges are over the browsers.

| | S | T | U | V |
|---|---|---|---|---|
| From an edit to its sound, median, small text, ms | 69 to 80 | 11 to 27 | 109 to 111 | 37 to 45 |
| The same, a text at 99% of the compiled size, ms | 118 to 151 | 64 to 220 | 152 to 243 | 121 to 220 |
| One core, nothing changes | 9 to 23% | 9 to 17% | 12 to 40% | 20 to 51% |

A second program changed a long past 20 times, every half second, while other sounds went on. One run for each number. "In pieces" is S with memory for the past that is made
in pieces of 32,768 samples when it is first written to.

| Median, longest and misses | Chromium | Firefox | WebKit |
|---|---|---|---|
| S, `.echo(170)` | 177, 253 ms, 2 misses (21 ms) | 131, 151 ms, none | 128, 136 ms, none |
| S, 12 sounds with 2 s of past | 142, 273 ms, 2 misses (29 ms) | 146, 226 ms, none | 264, 276 ms, 4 misses |
| In pieces, `.echo(170)` | 73, 77 ms, none | 74, 83 ms, none | not recorded |
| In pieces, 12 sounds with 2 s | 88, 103 ms, none | 94, 113 ms, none | 128, 136 ms, 2 misses |

- All misses of WebKit were in the first second, before the first change. It also stands still for 0.3 to 0.7 s after some starts of a page without an engine.
- 24 sounds, ten changes a second, Firefox, two runs: T stopped 5 times in each, 100 and 89 ms together. S in pieces missed once (35 ms) and not at all.
- With 8 other busy workers every trial lost sound in Firefox and WebKit. The runs of one trial differ as much as the trials, so they are not compared.

Memory in pieces makes every sample take two steps to find. Writing a block to a line of `dsp/ago_benchmark.mbt` took 890 to 1,050 ns and not 580 to 790 on native, and 715 to 778 and not
403 to 466 on wasm-gc.

## Working out a graph once for each sound

`Cue::replace` where every sound changes, with one block rendered after it. wasm-gc in release, Node 24, 25 changes after 5 that do not count, two runs of each side in turn.
Each sound uses one helper with so many saws. "Before" works out the graph for each of its 12 voices, "after" once.

| | Before, median and longest | After | One block |
|---|---:|---:|---:|
| 32 sounds, 2 saws | 8.0 to 8.7, 23.0 ms | 4.7 to 4.8, 9.9 ms | 0.4 ms |
| 30 sounds, 8 saws | 14.6 to 14.8, 20.1 ms | 6.4 to 6.8, 13.9 ms | 0.6 ms |
| 29 sounds, 16 saws | 29.3 to 30.8, 65.3 ms | 13.8 to 15.0, 20.7 ms | 0.9 ms |

Reading the sounds of such a text takes 2 to 3 ms, at most 5.2. Reading and compiling all of it takes 11 to 13 ms, at most 21, of which the engine in a worker does only a part.

A trial with a lead of 30 ms missed in Chromium and Firefox, and one of 45 ms did not. So 21 ms of 60 are still too much on a slower machine, and the engine has to go on rendering between two sounds of a change.

## As it was built

Measured on 2026-12-30 with `npm --prefix web/live run measure:playback -- <browser> 6`, on the same machine. 25 edits for each number, one every 0.2 to 0.25 s. The time is
from the call of `update` until the callback has taken a note of the new text. Notes come every 15.6 ms, so up to that much is waiting for the next one. What the audio device adds is not in it.
"Short" is one phrase, "long" is that one with 40 others that follow signals. "Busy" is a worker for each of the 8 cores that never rests.

| Median, longest and misses | Chromium | Firefox | WebKit |
|---|---|---|---|
| Short | 74, 91 ms, none | 73, 98 ms, none | 120, 630 ms, 2 misses |
| Short, busy | 74, 93 ms, none | 75, 87 ms, none | 88, 100 ms, none |
| Long | 83, 108 ms, none | 94, 105 ms, none | 96, 104 ms, none |
| Long, busy | 108, 121 ms, none | 132, 235 ms, 1 miss | 128, 176 ms, none |

The misses of WebKit are not of the engine. In 2 of 4 pages without an engine, the WebKit of Playwright called no audio callback for 0.4 to 0.65 s, about 0.6 s after audio began, and then
all of them at once. No lead that one would want covers that. Whether Safari does it is not known.

## Long pasts, changed while they play

Measured on 2026-12-30 with step 4, with the same program: `npm --prefix web/live run measure:playback -- <browser> 5 echo pasts`, in Chromium 6 seconds. 9 to 11 edits for each number, one
every 0.5 s. One run each. "Echo" is `.echo(170)` that becomes `.echo(169)` and back. "Pasts" is 12 sounds that each hear themselves after 2 s, for 12 voices, all changed at once.

| Median, longest and misses | Chromium | Firefox | WebKit |
|---|---|---|---|
| Echo | 112, 128 ms, none | 107, 118 ms, none | 168, 464 ms, 2 misses |
| Echo, busy | 226, 331 ms, 4 misses | 220, 253 ms, 3 misses | 208, 240 ms, 2 misses |
| Pasts | 116, 154 ms, none | 107, 124 ms, none | 112, 120 ms, none |
| Pasts, busy | 211, 343 ms, 1 miss | 192, 273 ms, 1 miss | 226, 270 ms, 4 misses |

Nothing is missing on a quiet machine in Chromium and Firefox, and these texts are as far as the limits go. The short text beside them took 74 ms. So the memory for the past stays in one piece: in
pieces every sample of every text would cost more. With a worker on each core that never rests, the first changes miss, and then the lead has grown. No note is lost by that, the music waits.

## The whole text in both workers (2026-12-31)

The engine worker reads the whole text again for each edit, to have its sounds. Until now it kept
the sounds that it had read last. `fa7c8e8a` against the branch of #805, step 5, in Node 26 on the
development PC (WSL2), which other work shares. An edit of the score every 100 ms, 55 of them, with
blocks rendered in between. Median of two runs each, in milliseconds:

| Text | Compile before | after | Take before | after |
|---|---|---|---|---|
| `examples/instruments/beep.mini` | 2.3, 2.9 | 2.7, 1.8 | 1.0, 1.1 | 1.3, 0.9 |
| `examples/instruments/five.mini` | 4.6, 3.4 | 8.0, 3.8 | 0.8, 0.6 | 2.1, 1.2 |
| 24 sounds, 24 patterns | 20.0, 13.3 | 25.0, 14.6 | 1.3, 0.9 | 3.9, 2.3 |

The first run of the new form was disturbed: one compile took 114 ms. In the second one, the longest
take was 5.5 ms. The engine is 60 ms ahead of the audio callback, so an edit has to stay well below
that. Reading again costs 1.4 ms with 24 sounds, which does not pay for a copy that has to be kept
in step with the text.
