# The modal bank, 2027-01-02

What `@dsp.ModalBank` costs, and how far `Float` takes it from the exact sound (#575). Modes lie evenly from 200 Hz to
20 kHz and fall by 60 dB in 3 to 0.5 s, at 48 kHz. `moon bench dsp/modal_bank_benchmark.mbt`, WSL2 on a shared PC.

## Cost of a block of 128 frames

| Modes | Native | Wasm-GC | JS |
|---:|---:|---:|---:|
| 8 | 2.40 µs | 2.96 µs | 9.8 µs |
| 16 | 4.66 µs | 5.20 µs | 17.9 µs |
| 32 | 8.99 µs | 10.17 µs | 33.5 µs |
| 64 | 17.79 µs | 19.17 µs | 65.2 µs |

A block lasts 2,667 µs, so 64 modes take 0.7% of it on this PC. To prepare a `ModeStep` takes 75 ns (Native), 85 ns
(Wasm-GC) or 44 ns (JS), about as long as 35 samples of one mode, and is needed only when a pitch or a decay changes.
`scripts/check-native-render-allocations.py` finds no allocation in `tick`, `process_in_place` and `reset`. A mode
remembers 8 bytes, and has 16 bytes of steps and weights.

## Error

The greatest difference from the sum of exact sines in the second after one push of 1:

| Modes | Difference | Peak of the sound |
|---:|---:|---:|
| 8 | 0.00047 | 7.7 |
| 16 | 0.00091 | 15.2 |
| 32 | 0.00147 | 30.3 |
| 64 | 0.00179 | 60.0 |

One mode of 55 Hz with a decay of 30 s differs by at most 0.0013, 4.4 s after the push. There the decay itself is rounded
most. Lower and higher modes with that decay differ by up to 0.0022, and at 192 kHz by 0.0053.

The plate of #649, struck six times with a decay four times as long, differs from the `Double` reference by 2.1e-5. Its
displacement crosses 0.20 in the same frames but for one, 30042 in place of 30043: in that frame the reference is 2e-6
below the threshold. The earlier trial with `Float` moved the same one ([record](../development/2026-12-18-dsp-plate-replay.md)).

Not measured: an RP2350, and how it sounds.

## What the bank needs of a state algebra (#393, #396)

- Each mode is its own state, and only the sum joins them. A bank is one owner: who reads its output twice must keep the
  value, as another `tick` is another sample.
- A strike adds to the state and never clears it. Only `reset` does, and it keeps the steps and weights.
- Steps and weights are not state: each can change between two samples, and the state goes on.
