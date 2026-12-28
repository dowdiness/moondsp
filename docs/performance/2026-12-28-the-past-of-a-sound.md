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
`instrument/place_benchmark_test.mbt` has the same scores.
