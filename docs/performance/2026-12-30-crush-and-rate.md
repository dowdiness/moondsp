# Crush and rate

`.crush(bits)` averages its steps between two samples, and `.rate(hertz)` changes its value between samples
([ADR-0061](../decisions/0061-a-bent-wave-is-averaged-between-samples.md), #841).

`moondsp`, one held `sine(pitch)`, 48 kHz. Wrong tones are all below 16 kHz that the effect would not make without samples,
against the rest. For `rate`, the tones at multiples of the rate, plus and minus the pitch, are wanted ones. In
brackets the same steps at whole samples, in a model with a sine at 0.9:

| | 110 Hz | 440 Hz | 1760 Hz |
|---|---:|---:|---:|
| `crush(2)` | −48 (−32) | −41 (−26) | −36 (−20) |
| `crush(4)` | −53 (−38) | −48 (−32) | −47 (−28) |
| `crush(6)` | −60 (−44) | −58 (−40) | −60 (−40) |
| `rate(1537)` | −49 (−34) | −39 (−23) | −43 (−23) |
| `rate(6380)` | −55 (−40) | −43 (−28) | −32 (−17) |
| `rate(12007)` | −57 (−44) | −45 (−32) | −33 (−20) |

`graph/graph_waveshape_benchmark.mbt`, a sine whose amount another sine moves, blocks of 128, one run on a shared machine. `plain` multiplies the two instead:

| µs a block | wasm-gc | native |
|---|---:|---:|
| plain | 1.58 | 1.54 |
| `warm` | 2.27 | 1.99 |
| `fold` | 3.57 | 2.74 |
| `crush` | 5.01 | 3.43 |
| `rate` | 2.82 | 2.06 |

A block lasts 2,667 µs, so each takes less than 0.2% of it for each voice. `crush` costs most, as it computes a power of 2 for every sample. Nothing is allocated while they play (`scripts/check-native-render-allocations.py`).
