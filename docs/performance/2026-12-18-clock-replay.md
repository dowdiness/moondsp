# Wasm-GC constructions in the test clock

The [clock replay fixture](../../dsp/clock_reference_test.mbt) on `db892847`
called `@math.sin` for every sample. Reducing eight turns to a single turn
and using `@trig.sine_of_turns` removed two GC constructions per frame.

| Frames | Original | Scalar sine |
|---:|---:|---:|
| 48 | 96 | 0 |
| 48,000 | 96,000 | 0 |
| 768,000 | 1,536,000 | 0 |

## Measurement

With moonc 1.0.0-rc2, copy the test clock and block renderer into a temporary
Wasm-GC foreign library. Initialize a 768,000-frame take and a single push at
290993 before counting. Export a function that calls `take.block(score, n)`
and returns `take.samples[n - 1]`. Build in release mode, disassemble with
`moon-wasm-opt --all-features -S`, run the repository's
[constructor instrumentation](../../scripts/instrument-wasm-allocations.py)
and reassemble without optimization. In Node 24.14.1 with
`--experimental-wasm-custom-descriptors`, use a fresh instance for each row.
Sum the changes in the exported `alloc:` counters over one call.
The counts cover the isolated block, excluding construction and comparison.
They measure executed GC constructors, not bytes or production latency.

Across the four [replay takes](../development/2026-12-18-dsp-clock-replay.md)
the maximum absolute difference from the original formula was
8.88 × 10⁻¹⁶. The new Native, JS and Wasm-GC outputs matched bit for bit
across all 3,072,000 samples. Partition checks still require exact equality.
