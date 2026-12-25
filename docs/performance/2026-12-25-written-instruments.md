# Instruments written in a score

The instruments of [`five.mini`](../../examples/instruments/five.mini) beside two
built-in ones. `moon bench` on WSL2, blocks of 128 at 48 kHz, one held voice. The
wasm-gc numbers are from the `moon` runner, not from a browser.

| Voice | native | wasm-gc |
|---|---:|---:|
| `pluck` (built in) | 3.6 µs | 2.9 µs |
| `bass` (built in) | 3.3 µs | 2.7 µs |
| `drum` | 5.7 µs | 5.3 µs |
| `tick` | 5.0 µs | 3.3 µs |
| `reed` | 5.5 µs | 4.3 µs |
| `bell` | 4.9 µs | 4.3 µs |
| `wind` | 6.1 µs | 5.5 µs |

A block lasts 2,667 µs, so a note takes about 0.2% of it. Two of the filters in
every voice, built in or written, are the ones that `.lpf` and `.hpf` set.

A player with the five instruments, playing only `bd`, takes 26.4 µs a block on
native, as one without them (26.4 µs). On wasm-gc it takes 27.5 µs instead of
26.6 µs, within the spread of the runs.

Reading the five instruments takes about 0.09 ms on both.
