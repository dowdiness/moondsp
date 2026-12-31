# The past of a sound

What `ago` costs, the node that reads what a signal was some time ago
([design](../plans/2026-12-28-sounds-after-a-phrase.md)). `moon bench` on WSL2, one ear,
blocks of 128 at 48 kHz, for `signal + 0.6 * self.ago(time)` through a low-pass filter.
Other programs ran at the same time, so these are the shortest times, and small differences mean nothing.

| Time ago | native | wasm-gc |
|---|---:|---:|
| 0.3 s, before copying whole pieces | 8.58 µs | 6.92 µs |
| 0.3 s | 3.9 µs | 2.6 µs |
| 0.0005 s, in runs of 24 samples | 4.8 µs | 3.1 µs |
| one sample | 11.8 µs | 12.7 µs |

Two things make it so:

- A loop runs in pieces as long as its shortest time, not sample by sample.
- While the time stands still, a piece of the past is copied, without asking for each
  sample where to read it.

## After a phrase

What one effect adds to a block of a whole player, both ears. Eight phrases with an effect
each were played in turn with the same eight without one, 6000 blocks of each. The fastest tenth of
the blocks is compared, in three runs on native and two on wasm-gc.

| | native | wasm-gc |
|---|---:|---:|
| `.echo(0.3)` | 7.4 to 8.4 µs | 7.1 to 7.3 µs |
| an effect that only passes the sound on | below 0.3 µs | 0.2 µs |
| `.echo(0.3)` asleep | below 0.1 µs | below 0.1 µs |

A block lasts 2,667 µs, so 64 echoes, the most that a score can have, take about a fifth of
it. The design aimed for at most 8 µs. Nearly all is the loop itself, twice, so a faster one needs a faster
filter or both ears in one graph. A score without effects renders the same samples as before.
`instrument/effect_benchmark_test.mbt` has the same scores.

## Values that change

The same on 2026-12-29, 4000 blocks of each and one run on each target, with patterns and signals in the
brackets and methods about sound after the effect. `thru` only passes the sound on.

| | native | wasm-gc |
|---|---:|---:|
| `.echo(0.3)` | 6.2 µs | 5.0 µs |
| `.echo("0.3 0.2", "0.6 0.5")` | 6.6 µs | 5.4 µs |
| `.echo(sine.range(0.29, 0.3))` | 9.8 µs | 9.6 µs |
| `.thru()` | 0.1 µs | 0.1 µs |
| `.thru().gain("1 0.5")` | 0.2 µs | 0.2 µs |
| `.thru().lpf(700).hpf(300).gain(sine).pan(tri).room(0.2).delay(0.2)` | 0.4 µs | 0.7 µs |

A time that always moves costs most, as each sample is then read between two places.

## A room or a delay before an effect

2026-12-31. `.room(0.5).echo(0.3)` gives the echo a room of its own, and `.delay(0.5).echo(0.3)` a delay
(`instrument/effect_benchmark_test.mbt`, one run on a shared machine, a whole player at 48 kHz, blocks of 128):

| µs a block | wasm-gc | native |
|---|---:|---:|
| four notes, one echo | 31.8 | 33.9 |
| the same in a delay | 32.9 | 36.7 to 39.4 |
| the same in a room | 42.1 | 48.9 |
| eight phrases, each with an echo | 88.5 | 90.6 |
| the same, each in a room | 186.5 | 207.2 |

So a room takes 10 to 15 µs and a delay 1 to 5 µs. 64 effects, the most that a score can have, take about 1.5 ms of a
block of 2.67 ms if each has a room that sounds. A room or a delay that is silent sleeps and takes nothing. Scores without one take
the time that they took before, and nothing more is allocated while they play.

## A shape in an effect

2026-12-31. The same benchmark, on wasm-gc, beside an effect without a shape:

| µs a block, on average | |
|---|---:|
| four notes | 28.0 |
| the same through `signal * signal` | 29.0 |
| the same through `signal * decay(0.1)` | 31.6 |

Scores without one take the time that they took before, and the probes of the audio thread count no more allocations with one.

## Effects in a rest

2026-12-31. An effect does not sleep any more while its section plays, so in a rest it costs what it does under notes. One
note and 119.5 s of rest through eight echoes in a row (`moondsp`, native, release, fastest of three): 4.6 s
to play and measure instead of 1.3 s, which is about 9 µs a block for each echo. The most that a block can take is what it was, as all effects can play at
once. Those of sections that do not play still sleep.
