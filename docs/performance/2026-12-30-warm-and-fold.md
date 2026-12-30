# Warm and fold

`.warm(amount)` and `.fold(amount)` average their curve between two samples
([ADR-0061](../decisions/0061-a-bent-wave-is-averaged-between-samples.md), #841).

`moondsp`, one held `sine(pitch)`, 48 kHz, 16-bit files. Wrong tones are all below 16 kHz that is at no multiple of the pitch, against
what is. About −81 dB is the file itself, as the unbent sine shows:

| | 110 Hz | 880 Hz | 1760 Hz | 3520 Hz |
|---|---:|---:|---:|---:|
| unbent | −81 | −80 | −82 | −81 |
| `warm(2)` | −82 | −82 | −82 | −70 |
| `warm(10)` | −83 | −61 | −44 | −39 |
| the curve of `warm(10)` read at samples, in a model | −126 | −51 | −32 | −23 |
| `fold(2)` | −80 | −80 | −80 | −79 |
| `fold(7)` | −81 | −81 | −75 | −18 |
| the curve of `fold(7)` read at samples | −81 | −81 | −68 | −4 |
| `saw`, unbent | −53 | −44 | −42 | −40 |
| `saw`, `warm(3)` | −50 | −41 | −38 | −34 |

Bent by next to nothing, a sine at 10 kHz is 2.0 dB quieter. A string `0.7 * self.ago(1 / 440).warm(1)` sounds at 438.0 Hz, 8 cents
flat, and one at 1760 Hz 31 cents flat. Without the bend both are in tune.

`graph/graph_waveshape_benchmark.mbt`, a sine whose amount another sine moves, blocks of 128, one run on a shared machine. `plain` multiplies the two instead:

| µs a block | wasm-gc | native |
|---|---:|---:|
| plain | 1.42 | 1.49 |
| `warm` | 1.91 | 1.96 |
| `fold` | 3.35 | 2.67 |

A block lasts 2,667 µs, so a bend takes less than 0.1% of it for each voice. Nothing is allocated while it plays
(`scripts/check-native-render-allocations.py`).
