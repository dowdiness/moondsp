# The past of a sound

What `ago` costs, the node that reads what a signal was some time ago
([design](../plans/2026-12-28-sounds-after-a-phrase.md)). `moon bench` on WSL2, one ear,
blocks of 128 at 48 kHz, for `signal + 0.6 * self.ago(time)` through a low-pass filter.
Other programs ran at the same time (load 13), so small differences mean nothing.

| Time ago | native | wasm-gc |
|---|---:|---:|
| 0.3 s, before copying whole pieces | 8.58 µs | 6.92 µs |
| 0.3 s | 3.59 µs | 2.93 µs |
| 0.0005 s, in runs of 24 samples | 3.97 µs | 3.20 µs |
| one sample | 11.35 µs | 12.04 µs |

A block lasts 2,667 µs. The design aims for at most 8 µs for an echo after a phrase, both
ears and all around it included. Two ears of the bare loop take about 7. Two things make
it so:

- A loop runs in pieces as long as its shortest time, not sample by sample.
- While the time stands still, a piece of the past is copied, without asking for each
  sample where to read it.
