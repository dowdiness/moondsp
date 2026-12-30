# A cleaner saw and square

An oscillator read a saw and a square as they are, with a jump at each edge. Now it rounds each edge
over the distance the read position moves in a sample, whether the pitch or a phase offset moves it (#841).

`moondsp`, one held note, 48 kHz. Wrong tones are all that is at no multiple of the pitch, against what is:

| | Before | After |
|---|---:|---:|
| `saw`, 110 Hz | −27 dB | −49 dB |
| `saw`, 1760 Hz | −15 dB | −37 dB |
| `square`, 1760 Hz | −17 dB | −39 dB |
| `saw(pitch, 0.3 * sine(pitch))`, 880 Hz | −14 dB | −35 dB |
| `saw` 1760 Hz, then `x - 0.3 * x * x * x` | −17 dB | −30 dB |

Edges rounded for the pitch alone give the bent saw −19 dB. `tri` has −45 dB at 1760 Hz as it is, and stays.

Two kinds of movement gain less, in a model of the same arithmetic:

- An offset that is new noise at every sample is no smooth movement. Below 8 kHz a square at 110 to
  1760 Hz is 0 to 3 dB further from the exact wave than with no rounding. An offset held for 48 samples
  or more, then moved at once, is 3 to 15 dB nearer to it.
- `Oscillator::tick_pulse` does not count the movement of the width. At up to 20 Hz that costs 2 dB at most. A width that
  another wave moves by 0.4 at the pitch leaves −21 to −33 dB, against −31 to −44 dB if it were counted.

Loudness (A-weighted) moves by 0.1 dB at most, and by 0.3 dB for the bent saw. Against before, `sawtooth`, `brass`, `strings`,
`lead` and `acid` differ by −27 to −37 dB.

`graph/graph_wave_benchmark.mbt`, one oscillator whose pitch moves, blocks of 128, old and new in turn, the
fastest of 4 rounds on a shared and busy machine:

| µs a block | wasm-gc before | after | native before | after |
|---|---:|---:|---:|---:|
| saw | 2.18 | 2.86 | 1.98 | 2.35 |
| square | 2.22 | 3.26 | 2.05 | 2.45 |
| sine | 2.60 | 3.06 | 2.05 | 2.48 |

A block lasts 2,667 µs, so a voice takes at most 0.04% more of it. The sine of a graph costs 0.4 µs more too, though it has no edges; one called directly
(`Oscillator::tick_sine`) costs the same as before, about 2.7 ns a sample on both sides.
