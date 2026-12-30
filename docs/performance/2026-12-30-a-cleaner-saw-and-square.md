# A cleaner saw and square

A graph read a saw and a square as they are, with a jump at each edge. Now it plays them with
`BandLimitedOscillator`, which rounds each edge over two samples (#841).

`moondsp`, one held note, 48 kHz. Wrong tones are all that is at no multiple of the pitch, against what is:

| | Before | After |
|---|---:|---:|
| `saw`, 110 Hz | −27 dB | −49 dB |
| `saw`, 1760 Hz | −15 dB | −37 dB |
| `square`, 1760 Hz | −17 dB | −39 dB |
| `saw` 1760 Hz, bent: `x - 0.3 * x * x * x` | −17 dB | −30 dB |
| `saw(pitch, 0.3 * sine(pitch))`, 880 Hz | −14 dB | −19 dB |

The edges are rounded for the pitch and not for what `bend` adds, so a saw that is bent fast gains little.
`tri` has −45 dB at 1760 Hz as it is, and stays.

Loudness (A-weighted) moves by 0.1 dB at most. Against before, `sawtooth`, `brass`, `strings`, `lead` and `acid` differ
by −27 to −37 dB.

`graph/graph_wave_benchmark.mbt`, one oscillator whose pitch moves, blocks of 128, old and new in turn on a shared machine, the
fastest of 5 rounds on wasm-gc and of 4 on native. The unchanged sine shows how far to trust it:

| µs a block | wasm-gc before | after | native before | after |
|---|---:|---:|---:|---:|
| saw | 2.35 | 4.22 | 2.39 | 2.90 |
| square | 2.20 | 3.98 | 2.78 | 3.56 |
| sine | 2.53 | 2.91 | 2.70 | 3.02 |

A block lasts 2,667 µs, so a saw takes about 0.07% more of it in a browser.
