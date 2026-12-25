# ADR-0042: DSP signals use Float; processor state keeps the precision it needs

- **Status:** Accepted 2026-12-09. [Issue #458](https://github.com/dowdiness/moondsp/issues/458) tracks implementation; [PR #523](https://github.com/dowdiness/moondsp/pull/523) covers the remaining DSP signal paths.
- **Date:** 2026-12-08
- **Source:** [Issue #458](https://github.com/dowdiness/moondsp/issues/458), [precision study and reproducible measurements](../performance/float-study/README.md)
- **Refined by:** [ADR-0044: voice hot-path numerics](0044-voice-hot-path-numerics.md) (accepted 2026-12-12) for oscillator phase and `PhaseStep` in decision 2; the [one-filter measurements](../performance/2026-12-25-one-filter.md) (2026-12-25) for the filter.
- **Related:** [ADR-0010: compiled graph boundary](0010-compiled-template-runtime-boundary.md), [ADR-0026: sample playback](0026-sample-playback.md), [ADR-0027: allocation-free trigonometry](0027-scalar-trig-leaf.md)

## Context

Before the migration, `SampleStore` held `Float` samples and Web Audio supplied binary32 output buffers, while `AudioBuffer`, processor sample I/O and compiled graph lanes used `Double`. A one-second mono delay at 48 kHz needs 384,000 bytes of sample payload in binary64 and 192,000 in binary32. In a compiled two-operator PM graph, narrowing only the lanes produced an RMS error of 4.20 × 10⁻⁸ against the analytic waveform over 2,048 samples. Native timing trials reversed order between runs: the storage saving does not establish a speedup.

The same narrowing can change the behavior of a processor. At 48 kHz, adding a 1 mHz step to a binary32 phase of 0.5 turns leaves it unchanged. At 1 Hz cutoff and Q = 10, rounding the current biquad's normalized coefficients to binary32 places a pole at +1, even when setup uses `Double`. These are valid inputs, not round-off differences that a larger test tolerance should hide.

## Decision

1. **Use MoonBit `Float` directly for prepared DSP signals.** This covers static processor sample I/O, `AudioBuffer` and its read-only `BufferView`, and compiled graph lanes, including audio-rate modulation and feedback taps. ±1 is nominal full scale; mixing and modulation do not implicitly clip there. Static composition and compiled graphs share one signal contract and one implementation of each operation.

2. **Choose state by what it must represent.** Keep oscillator phase and `PhaseStep`, the current biquad's coefficients and recurrence, and `SamplePlayer`'s fractional read position in `Double`. Use `Float` for sample and delay storage; keep ring indices and ramp countdowns integral. Keep the transport sample clock integral and musical positions rational. A different accumulator, phase representation or filter form needs evidence for its own domain; it does not require a second signal type. The [per-processor table](../performance/float-study/types.md) gives the reasons and candidate tests.

   [ADR-0044](0044-voice-hot-path-numerics.md) refines this decision: oscillator phase and `PhaseStep` are Q0.32 integers, not `Double`. A filter is a state-variable filter in `Float`, not a biquad in `Double`: its state survives low cutoffs in `Float` ([measurements](../performance/2026-12-25-one-filter.md)), and it stays stable while its cutoff moves. The rest of this decision stands.

3. **Convert at the boundary that owns the value.** Authoring and control APIs can retain `Double` Hz, seconds and ratios. When compile, prepare or a parameter update narrows a value, check the domain in the representation the processor will use. Reject a finite gain that becomes infinity or a strictly positive parameter that becomes zero; a rejected edit leaves the prior state intact. An ordinary amplitude may round to zero. Dynamic signals retain each operator's existing NaN and infinity behavior.

4. **Host and file formats keep their own contracts.** The adapter owns conversion to integer PCM or a host's binary64 buffer. Offline WAV and FLAC paths must not lose information by passing through a DSP lane. `AudioBuffer::adopt` shares compatible storage; matching element types alone do not make a host-owned pointer or a Wasm-GC array borrowable. The adapter must also establish layout, alignment, lifetime and ownership, or copy into preallocated storage.

## Invariants

- Constant folding rounds at the same signal boundaries as runtime evaluation. With two `Mix` nodes, `(16777216 + 1) + (-16777216)` yields zero; folding in `Double` and narrowing only at the output yields one.
- Changing width preserves causal delay, read-before-write order, non-accumulating PM offsets, reset versus retrigger, and instance ownership during state transfer. Splitting a block must not move an event to another sample.
- Compile graphs and allocate buffers before rendering. A change in precision must not introduce allocation, a runtime precision switch, or per-sample adapters around the old engine.

## Consequences and alternatives

Callers using `Double` samples must migrate with the sample-returning APIs. Native and Wasm buffers can use four bytes per sample; the JS backend need not store a MoonBit array as a `Float32Array`. The signal contract makes no guarantee about callback time, power, voice count or zero-copy host I/O.

Keeping every signal in `Double` would preserve the former sample APIs at the cost of wider buffers. Using `Float` for every state fails the phase and filter cases above. A `Sample` alias would add no invariant, and a wrapper would require conversions without solving either case. Parameterizing the engine over precision would add public API and test combinations without a demonstrated need for two production engines. Fixed-point phase remains a candidate for embedded measurements, not a requirement for all targets.

## Verification

Before migrating each processor, compare the proposed representation with the pinned implementation and an independent reference where available. Check the property that can fail: phase advance and frequency error, pole location and impulse decay, exact ramp landing and intermediate steps, fractional positions in long buffers, or event offsets across block partitions. Check generated code and render allocations on the affected backends. The [migration plan](../performance/float-study/migration.md) specifies the tests and acceptance criteria.

Measure the actual RP2350 and ESP32-S3 workloads, including glide, retune and PCM conversion, before claiming a practical voice budget. If a required modulation range cannot survive a `Float` signal boundary, and retaining precision inside its owning processor cannot fix it, revisit this decision before changing the public API.
