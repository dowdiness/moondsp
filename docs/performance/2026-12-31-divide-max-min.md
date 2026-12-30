# Divide, max and min

`a / b`, `max(a, b)` and `min(a, b)` are exact at each sample ([ADR-0063](../decisions/0063-a-divisor-stays-away-from-0.md), #858).

`graph/graph_calculation_benchmark.mbt`, two moving signals into one calculation, blocks of 128, one run on a shared machine:

| µs a block | wasm-gc | native |
|---|---:|---:|
| product | 1.71 | 1.77 |
| divide | 1.73 | 1.74 |
| `max` | 1.82 | 1.67 |
| `min` | 1.73 | 1.96 |

The differences are within the noise of the run: each costs what a product does. Nothing is allocated while they play
(`scripts/check-native-render-allocations.py`).

An average between two samples, as `.warm` has, was computed in a model at 48 kHz and not built. Wrong tones against
right ones of a sine, exact and averaged, in dB:

| | clip, driven 1.5 times | clip, driven 8 times | `max(x, -x)` |
|---|---:|---:|---:|
| 223 Hz | −70, −77 | −54, −61 | −59, −66 |
| 1770 Hz | −43, −50 | −27, −33 | −32, −38 |
| 3527 Hz | −31, −37 | −15, −22 | −24, −31 |
