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

Loudness (A-weighted) moves by 0.1 dB at most. Against before, `sawtooth`, `brass`, `strings`, `lead` and `acid` differ by −27 to
−37 dB. The oscillator alone takes 0.94 ns a sample instead of 0.63 ns (native, 440 Hz). `graph/graph_wave_benchmark.mbt`
measures it in a graph.
