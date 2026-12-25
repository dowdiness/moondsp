# Instruments written in a score

The instruments of [`five.mini`](../../examples/instruments/five.mini) beside two
built-in ones. `moon bench` on WSL2, blocks of 128 at 48 kHz, one held voice. The
wasm-gc numbers are from the `moon` runner, not from a browser.

| Voice | native | wasm-gc |
|---|---:|---:|
| `pluck` (built in) | 3.8 µs | 3.6 µs |
| `bass` (built in) | 3.6 µs | 3.3 µs |
| `drum` | 6.1 µs | 6.8 µs |
| `tick` | 5.4 µs | 4.0 µs |
| `reed` | 6.3 µs | 6.6 µs |
| `bell` | 5.9 µs | 5.2 µs |
| `wind` | 6.9 µs | 7.0 µs |

A block lasts 2,667 µs, so a note takes 0.15% to 0.26% of it. Two of the filters in
every voice, built in or written, are the ones that `.lpf` and `.hpf` set.

A player with the five instruments, playing only `bd`, takes 27.5 µs a block on
native and one without them 27.9 µs. On wasm-gc it is 33.2 µs and 35.4 µs. The
difference is within the spread of the runs.

Reading the five instruments takes about 0.1 ms on both.
