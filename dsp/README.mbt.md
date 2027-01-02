# DSP primitives

`dsp` provides the stateful building blocks used to generate and process audio.
It owns sample buffers, oscillators, envelopes, filters, delays, mixing, pan,
and parameter smoothing. Graph compilation belongs to the `graph` package.

## Architecture context

In moondsp's layered design, `dsp` is the foundational, platform-independent
signal processing leaf layer:

```text
[ mini ] (text notation)
   ↓
[ pattern / song ] (musical time & event streams)
   ↓
[ scheduler ] (event-to-voice scheduling)
   ↓
[ voice ] / [ engine ] (voice allocation & mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] ← (primitives: buffers, oscillators, filters, envelopes)
```

- **Upstream consumers**: [`graph/`](../graph/) compiles DAG nodes down to
  reusable `dsp` primitives; [`voice/`](../voice/) and [`engine/`](../engine/)
  orchestrate block-level processing across preallocated buffers.
- **Downstream dependencies**: None. `dsp` is a pure leaf package with no
  dependencies on graph topologies, voices, timing, or host platforms.

## API quick reference

| Category | Types / Primitives | Key operations |
|---|---|---|
| **Context & Buffers** | `DspContext`, `SampleRate`, `AudioBuffer`, `StereoBuffer`, `StereoView`, `MutStereoView` | `SampleRate(hz)`, `DspContext::make_buffer`, `AudioBuffer::filled`, `AudioBuffer::wrap`, `AudioBuffer::fill`, `AudioBuffer::set`, `AudioBuffer::get`, `AudioBuffer::all`, `AudioBuffer::any`, `AudioBuffer::view`, `AudioBuffer::mut_view`, `StereoBuffer::view`, `StereoBuffer::mut_view`, `sanitize_buffer` |
| **Generators** | `Oscillator`, `PhaseStep`, `Noise`, `Waveform`, `ModalBank`, `ModeStep` | `PhaseStep::from_hz(freq_hz, sample_rate)`, `Oscillator::fill_waveform`, `Oscillator::tick_sine`, `Noise::fill`, `Noise::tick`, `Noise::reset`, `ModeStep(hz~, decay_seconds~, sample_rate)`, `ModalBank(steps)`, `ModalBank::set_step`, `ModalBank::set_strike`, `ModalBank::set_pickup`, `ModalBank::tick` |
| **Envelopes & Modulation** | `Adsr`, `Shape`, `StageTime`, `SustainLevel`, `StepSmoother`, `SmoothingTime`, `Ramp`, `RampTime`, `Lfo`, `LfoShape`, `EnvStage` | `StageTime::seconds(seconds, sample_rate)`, `SustainLevel(level)`, `SmoothingTime::seconds(seconds, sample_rate)`, `RampTime::seconds(seconds, sample_rate)`, `Adsr::gate_on`, `Adsr::gate_on_with`, `Adsr::gate_off`, `Adsr::fill`, `Adsr::tick`, `Adsr::set_attack`, `Adsr::set_decay`, `Adsr::set_sustain`, `Adsr::set_release`, `Shape::gate_on`, `Shape::gate_off`, `Shape::tick`, `Shape::is_idle`, `Shape::reset`, `StepSmoother::set_target`, `StepSmoother::tick`, `StepSmoother::current`, `Ramp::set_target`, `Ramp::tick`, `Ramp::reset`, `Lfo(shape, seed?)`, `Lfo::tick`, `Lfo::fill`, `Lfo::reset`, `unipolar` |
| **Filters & Space** | `Svf`, `FilterMode`, `CutoffFrequency`, `QFactor`, `PanPosition`, `StereoReverb`, `MonoReverb` | `CutoffFrequency::hz(hz, sample_rate)`, `QFactor(q)`, `CutoffFrequency::nearest_hz(hz, sample_rate)`, `Svf(q~)`, `Svf::set_q`, `Svf::tick`, `Svf::tick_mode`, `Svf::process_in_place`, `PanPosition(position)`, `PanPosition::gains`, `StereoReverb(sample_rate, decay_seconds~, damping~)`, `StereoReverb::process`, `MonoReverb(sample_rate, decay_seconds?, damping?)`, `MonoReverb::tick`, `MonoReverb::process_in_place` |
| **Dynamics & Routing** | `Mix`, `DelayLine`, `DelaySamples`, `FractionalDelayLine`, `FractionalDelaySamples`, `FeedbackAmount` | `DelaySamples(samples~, capacity~)`, `FractionalDelaySamples(samples~, capacity~)`, `FeedbackAmount(amount)`, `Mix::process`, `DelayLine::process_in_place`, `DelayLine::tick`, `DelayLine::set_feedback`, `FractionalDelayLine::read`, `FractionalDelayLine::write`, `FractionalDelayLine::tick`, `FractionalDelayLine::tick_with_delay`, `FractionalDelayLine::process_modulated_in_place`, `FeedbackAmount::max` |
| **Algebraic Patching** | `ArithSym`, `DspSym`, `FilterSym`, `DelaySym`, `StereoSym` | Finally-tagless traits: `constant`, `oscillator`, `adsr`, `filter`, `delay`, `pan`, `output` |

## Process one block

`DspContext` carries the sample rate and block size. `AudioBuffer` wraps a
`FixedArray[Float]` used for one block of samples.

Values are parsed once, where they enter, into types that cannot hold a bad
value: `SampleRate(hz)` is finite and at least 1 Hz, and `PhaseStep::from_hz(freq_hz,
sample_rate)` is a finite phase step. Envelope, filter, delay and pan parameters
are parsed the same way (`StageTime`, `SustainLevel`, `CutoffFrequency`,
`QFactor`, `DelaySamples`, `FractionalDelaySamples`, `FeedbackAmount`,
`PanPosition`), and so are a reverb's decay and damping when `StereoReverb` is
built. Each raises `DspValueError` on bad input. Code that holds them needs no
checks, so processors do not re-check the sample rate, and an oscillator's
phase cannot become NaN. For a value already known to be valid, `assume_valid`
builds one without raising, so without allocating on wasm-gc.

```mbt check
///|
test "render one oscillator block" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let output = context.make_buffer()
  let oscillator = @dsp.Oscillator()

  oscillator.fill_waveform(
    output.mut_view(),
    waveform=@dsp.Waveform::Sine,
    step=@dsp.PhaseStep::from_hz(440.0, context.sample_rate),
  )

  assert_eq(output.length(), 128)
  assert_true(output.any(sample => sample != 0.0))
  assert_true(output.all(sample => sample.is_finite() && sample.abs() <= 1.0))
}
```

Most processors write into an existing buffer. Create state and buffers before
the audio callback, then reuse them for every block.

## Buffers and ownership

Use `AudioBuffer::filled(size)` or `DspContext::make_buffer()` to allocate a new
buffer. `AudioBuffer::copy_of(samples)` copies a `FixedArray`; `AudioBuffer::wrap`
wraps it without copying. `AudioBuffer::view()` (and slice syntax `buf[:]` / `buf[start:end]`) gives a
read-only `ArrayView[Float]` of the same samples; graphs hand out their output
this way.

```mbt check
///|
test "mix adds one buffer into another in place" {
  let buffer = @dsp.AudioBuffer::filled(4, init=0.5)
  let other = @dsp.AudioBuffer::filled(4, init=0.25)

  buffer.mix_from(other.view())

  assert_true(buffer.all(sample => sample == 0.75))
}
```

`set` and `fill` store samples as given; the owner that hands out a block
replaces non-finite samples and counts them. Processors also respect the
smaller of the context block size and the buffer length.

## Available primitives

| Primitive | Purpose |
|---|---|
| `Oscillator` | Sine, saw, square, and triangle waveforms |
| `Noise` | Seeded white-noise source |
| `ModalBank` | Modes that a strike sets ringing, each with its own pitch and decay: a plate, a bar or a bell |
| `Adsr` | Gate-driven attack, decay, sustain, and release |
| `Shape` | A level that rises, holds, falls and is let go. With only a decay it falls 60 dB in its time, whatever the length of the note |
| `Svf` | Low-pass, high-pass, and band-pass filtering, steady or with its cutoff moving every sample |
| `DelayLine` | Integer-sample delay with feedback |
| `FractionalDelayLine` | Fractional-sample linearly interpolated delay with multi-tap reads and modulation |
| `Mix` | Add one buffer into another |
| `PanPosition` | Equal-power pan gains (`PanPosition::gains` -> `StereoGains`) |
| `StepSmoother` | Glide a `PhaseStep` one-pole toward a target, exactly in whole Q0.32 units |
| `Ramp` | Move a `Float` control in a straight line to a target over a fixed length, then rest |
| `Lfo` | Move something slowly: a sine, a triangle, a smooth random drift or held random values, in [-1, 1] |
| `StereoReverb` | Shared stereo reverb processing |
| `MonoReverb` | A small mono room in `Float`, for an embedded target |

Stateful processors provide `reset()` when their history must be cleared.

## Build a manual signal chain

The primitive API is useful for fixed processing paths and custom hosts. This
example generates a saw wave, filters it, and pans it to stereo:

```mbt check
///|
test "process a mono source into stereo" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let mono = context.make_buffer()
  let left = context.make_buffer()
  let right = context.make_buffer()
  let oscillator = @dsp.Oscillator()
  let filter = @dsp.Svf(q=@dsp.QFactor(0.707))
  let cutoff = @dsp.CutoffFrequency::hz(1200.0, context.sample_rate)
  let position = @dsp.PanPosition(-0.5)

  oscillator.fill_waveform(
    mono.mut_view(),
    waveform=@dsp.Waveform::Saw,
    step=@dsp.PhaseStep::from_hz(220.0, context.sample_rate),
  )
  filter.process_in_place(mono.mut_view(), cutoff~, mode=LowPass)
  let gains = position.gains()
  let left_gain = gains.left
  let right_gain = gains.right
  for index in 0..<context.block_size {
    left.set(index, mono.get(index) * left_gain)
    right.set(index, mono.get(index) * right_gain)
  }

  assert_true(left.any(sample => sample != 0.0))
  assert_true(right.any(sample => sample != 0.0))
  assert_true(left.all(Float::is_finite))
  assert_true(right.all(Float::is_finite))
}
```

Use the `graph` package when the signal path must be authored, optimized,
compiled, or replaced at runtime.

## Delay and feedback

`DelayLine` allocates its circular buffer, of a `DelaySamples`' capacity, at
construction. Processing and parameter updates reuse that storage.

```mbt check
///|
test "delay returns an impulse after its delay" {
  let delay = @dsp.DelayLine(@dsp.DelaySamples(samples=2, capacity=8))

  assert_true(delay.tick(1.0) == 0.0)
  assert_true(delay.tick(0.0) == 0.0)
  assert_true(delay.tick(0.0) == 1.0)
}
```

For fractional offsets, multi-tap reads, and continuous delay modulation, use
`FractionalDelayLine`. It uses linear interpolation over a fixed-capacity ring
buffer with constant-time `reset()`:

- **Frequency response and interpolation tradeoffs**: Linear interpolation
  (`s0 + frac * (s1 - s0)`) preserves unity gain at DC and is exact at integer
  offsets (`frac == 0.0`), while introducing mild high-frequency roll-off that
  peaks at half-sample offsets (`frac == 0.5`, `-3 dB` at `fs / 4`, null at
  Nyquist). It is fast and allocation-free for modulated delays and chorus
  building blocks; higher-order cubic/allpass interpolation is only needed when
  bright high-frequency waveguide tuning is required.
- **Read/write ordering and modulation discontinuities**: Call `read(delay)` one
  or more times before `write(sample)` to read multiple taps without advancing
  the write cursor (causal minimum `1.0`, maximum `capacity`). For per-sample
  modulation, `tick_with_delay` and `process_modulated_in_place` sweep smoothly without
  integer-step zipper noise; smooth abrupt control-rate jumps with a `Ramp`
  and stay inside `[1.0, capacity]` (or
  `[0.0, capacity]` for `tick_with_delay`) to avoid clamp discontinuities.
- **Feedback behavior**: Feedback is bounded to `±0.99` via `FeedbackAmount`.
  At `0.0`, `tick` is a passthrough with no feedback; in `(0.0, 1.0)`, feedback
  uses `d * x[n - 1] * feedback` so it stays strictly causal, continuous at
  both `0.0` and `1.0`, and BIBO-stable.

```mbt check
///|
test "modulated fractional delay sweeps smoothly" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let source = @dsp.Oscillator()
  let lfo = @dsp.Oscillator()
  let tone_step = @dsp.PhaseStep::from_hz(220.0, sample_rate)
  let lfo_step = @dsp.PhaseStep::from_hz(1.2, sample_rate)
  let delay = @dsp.FractionalDelayLine(
    @dsp.FractionalDelaySamples(samples=240.0, capacity=512),
    feedback=@dsp.FeedbackAmount(0.25),
  )

  let mut max_abs = 0.0F
  for _ in 0..<256 {
    let input = source.tick_sine(step=tone_step)
    let mod_delay = 240.0 + 32.0 * lfo.tick_sine(step=lfo_step).to_double()
    let out = delay.tick_with_delay(input, mod_delay)
    assert_true(out.is_finite())
    if out.abs() > max_abs {
      max_abs = out.abs()
    }
  }
  assert_true(max_abs > 0.0)
}
```

A feedback loop always needs stored state. Do not build an instantaneous cycle;
use `DelayLine`, `FractionalDelayLine`, or the graph package's feedback model
to provide the delay.

### Hold what was heard, and read it

Leave out `write` and a `FractionalDelayLine` holds its last samples, for as many
read heads as you like. Position `p` in it, where 0 is the oldest sample, lies
`capacity - p` samples behind the last write. The newest is at `capacity - 1`: past
it a head stands still, so a loop joins its own ends.

```mbt check
///|
test "two heads read a held capture" {
  let line = @dsp.FractionalDelayLine(
    FractionalDelaySamples(samples=1.0, capacity=4),
  )
  for sample in ([0.1, 0.2, 0.3, 0.4, 0.5] : Array[Float]) {
    line.write(sample)
  }
  let at = (position : Double) => line.read(4.0 - position)

  assert_eq(at(0.0), 0.2)
  assert_eq(at(3.0), 0.5)
  assert_true((at(1.5) - 0.35).abs() < 1.0e-6)
}
```

120 ms at 48 kHz are 5,760 samples, or 23,040 bytes. Neither `read` nor `write`
allocates. Read before you write in the same sample: after the write, each delay
means the sample after it. `frozen_reads_test.mbt` has the details.

## Real-time allocation rule

The processing path is designed to reuse preallocated state:

- construct processors before playback;
- allocate output and scratch buffers before the callback;
- reuse the same buffers for each block;
- update parameters on existing processors;
- do not create arrays, maps, processors, or closures in the sample loop.

This rule covers calls such as `process()` and `tick()`. Constructors,
`AudioBuffer::filled`, and `DspContext::make_buffer` allocate and belong on the
control side.

## Finally Tagless patches

The open traits describe DSP programs without choosing a representation:

- `ArithSym` — constants, multiplication, mixing, and clipping;
- `DspSym` — oscillators, noise, envelopes, gain, and output;
- `FilterSym` — a filter whose cutoff is a signal;
- `DelaySym` — delay lines;
- `StereoSym` — panning to stereo and mixing down to mono.

A generic patch can be interpreted by any type that implements the required
traits:

```mbt nocheck
///|
fn[T : @dsp.FilterSym] filtered_tone() -> T {
  let frequency = @dsp.ArithSym::constant(220.0)
  let oscillator = @dsp.DspSym::oscillator(frequency, @dsp.Waveform::Saw)
  let filtered = @dsp.FilterSym::filter(
    oscillator,
    @dsp.FilterMode::LowPass,
    @dsp.ArithSym::constant(1200.0),
    0.707,
  )
  @dsp.DspSym::output(@dsp.DspSym::gain(filtered, 0.25))
}
```

The graph package supplies the concrete graph representation and compiler. A
custom interpreter can implement the same traits for analysis or another
backend.

## Package boundary

`dsp` contains reusable sample-processing code only. It does not know about
pattern time, voices, graph topology, AudioWorklet messages, or CLAP hosts.

- [Technical reference](https://github.com/dowdiness/moondsp/blob/main/docs/technical-reference.md) — runtime behavior and
  real-time constraints.
- [Blueprint](https://github.com/dowdiness/moondsp/blob/main/docs/blueprint.md) — the larger engine architecture.
- [`graph/`](../graph/) — compiled graphs, hot-swap, and topology editing.
