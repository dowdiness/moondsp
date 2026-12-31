///|
/// What an `Oscillator` plays.
#derive(Eq)
pub(all) enum Waveform {
  Sine
  Saw
  Square
  Triangle
}

///|
/// Maximum self-feedback depth in turns for `Oscillator::tick_waveform_feedback`.
pub const MAX_OSC_FEEDBACK : Double = 1.0

///|
const MAX_OSC_FEEDBACK_F : Float = 1.0

///|
/// An oscillator whose phase is a Q0.32 fraction of a turn that wraps by
/// overflow (ADR-0044 decision 1): a nonzero step always moves it, and
/// nothing folds, calls `floor` or uses `Double` per sample.
///
/// A saw, a square and a pulse jump, and a jump read only at whole samples
/// makes tones that belong to no pitch. So each of their edges is rounded
/// (PolyBLEP) over the distance the read position moves in a sample, whether
/// the step or an offset moves it. A position that stands still reads sharp
/// edges.
///
/// An offset that is noise, new at every sample, is not smooth movement:
/// rounding gains nothing there.
struct Oscillator {
  mut phase : UInt32
  /// How far from the phase the last sample was read.
  mut offset : UInt32
  /// Last two output samples for 2-sample averaged self-feedback FM.
  mut prev1 : Float
  mut prev2 : Float
}

///|
/// Create a new oscillator at phase zero.
pub fn Oscillator::Oscillator() -> Oscillator {
  { phase: 0, offset: 0, prev1: 0.0, prev2: 0.0, }
}

///|
/// Return the oscillator to its state when new.
pub fn Oscillator::reset(self : Oscillator) -> Unit {
  self.phase = 0
  self.offset = 0
  self.prev1 = 0.0
  self.prev2 = 0.0
}

///|
/// The phase in turns, in [0, 1), exactly, for tests and diagnostics.
pub fn Oscillator::phase(self : Oscillator) -> Double {
  self.phase.to_double() * TWO_POW_MINUS_32
}

///|
/// Go on from where `source` is. The two stay separate oscillators.
pub fn Oscillator::copy_state_from(
  self : Oscillator,
  source : Oscillator,
) -> Unit {
  self.phase = source.phase
  self.offset = source.offset
  self.prev1 = source.prev1
  self.prev2 = source.prev2
}

///|
/// How far an oscillator's phase moves in one sample: a Q0.32 fraction of a
/// turn, two's complement, so it lies in [-1/2, 1/2) turn and a whole number
/// of turns does not change it. Every conversion to a step truncates the
/// turns asked for toward zero to whole units of 2⁻³² turn, then folds them
/// modulo 2³²: a step is within one unit, `sample_rate / 2³²` Hz (11.2 µHz
/// at 48 kHz), of the turns asked for. Below half a turn it plays up to one
/// unit slow, and a frequency under one unit is a zero step: the oscillator
/// holds still. Equality and ordering follow the units, so frequencies that
/// truncate to the same unit are equal.
#valtype
#derive(Eq, Compare, Debug)
struct PhaseStep {
  units : Int32
}

///|
/// The step of `freq_hz` at `sample_rate`: `freq_hz / sample_rate` turns,
/// prepared in `Double`.
pub fn PhaseStep::from_hz(
  freq_hz : Double,
  sample_rate : SampleRate,
) -> PhaseStep raise DspValueError {
  guard is_finite(freq_hz) else { raise InvalidFrequency(freq_hz) }
  step_of_turns(freq_hz / sample_rate.hz)
}

///|
/// `PhaseStep::from_hz(freq_hz, sample_rate)` for `freq_hz` known to be finite,
/// without raising; aborts otherwise.
pub fn PhaseStep::assume_valid_hz(
  freq_hz : Double,
  sample_rate : SampleRate,
) -> PhaseStep {
  guard is_finite(freq_hz) else { abort("not a finite frequency") }
  step_of_turns(freq_hz / sample_rate.hz)
}

///|
/// The step of `turns` per sample computed on the audio path in `Float`
/// (a frequency that is a signal), by the same rule. NaN or an infinity is
/// a zero step, so the phase holds.
pub fn PhaseStep::from_float_turns(turns : Float) -> PhaseStep {
  match units_of_turns(turns) {
    Some(units) => { units: units.reinterpret_as_int(), }
    None => { units: 0, }
  }
}

///|
/// `turns` (finite) as a step, truncated toward zero modulo 2³².
fn step_of_turns(turns : Double) -> PhaseStep {
  if turns.abs() < 0.5 {
    // |turns · 2³²| < 2³¹.
    { units: (turns * TWO_POW_32).to_int(), }
  } else {
    // Exact; |fraction| < 1, so the product fits Int64 and wraps to 32 bits.
    let fraction = turns - turns.trunc()
    { units: (fraction * TWO_POW_32).to_int64().to_int(), }
  }
}

///|
/// `turns` as Q0.32 units modulo 2³², truncated toward zero, or `None` for
/// NaN or an infinity. Below half a turn the product keeps 2⁻³² turn; from
/// half a turn up a binary32 value has no bits below 2⁻²⁴ turn, so its whole
/// number of 2⁻²⁴ turns is exact, and only its low 24 bits matter. Every
/// conversion is of a value the branch has shown to be within `Int`, so none
/// needs `Float::to_int`'s NaN and range checks.
fn units_of_turns(turns : Float) -> UInt32? {
  let magnitude = turns.abs()
  if magnitude < 0.5 {
    // |turns · 2³²| < 2³¹.
    Some(in_range_int(turns * TWO_POW_32_F).reinterpret_as_uint())
  } else if magnitude < 128.0 {
    // |turns · 2²⁴| < 2³¹, a whole number; the shift drops the whole turns.
    Some(in_range_int(turns * TWO_POW_24_F).reinterpret_as_uint() << 8)
  } else if magnitude <= @float.max_value {
    // |fraction · 2²⁴| < 2²⁴.
    let fraction = turns - turns.trunc()
    Some(in_range_int(fraction * TWO_POW_24_F).reinterpret_as_uint() << 8)
  } else {
    None
  }
}

///|
/// `value` truncated toward zero. `value` must be a number strictly between
/// −2³¹ − 1 and 2³¹: outside that, or for NaN, the result is unspecified on
/// native and JS and traps on wasm.
fn in_range_int(value : Float) -> Int32 = "%f32.to_i32"

///|
const TWO_POW_32 : Double = 4294967296.0

///|
const TWO_POW_MINUS_32 : Double = 2.3283064365386963e-10

///|
const TWO_POW_32_F : Float = 4294967296.0

///|
const TWO_POW_24_F : Float = 16777216.0

///|
/// The step in turns per sample, in [-1/2, 1/2), exactly.
pub fn PhaseStep::turns(self : PhaseStep) -> Double {
  self.units.to_double() * TWO_POW_MINUS_32
}

///|
/// The frequency this step plays at `sample_rate`, in Hz.
pub fn PhaseStep::freq_hz(self : PhaseStep, sample_rate : SampleRate) -> Double {
  self.turns() * sample_rate.hz
}

///|
/// This step times `ratio`: the step of a frequency `ratio` times this one,
/// prepared in `Double`. It scales the quantized step, so it is within
/// `|ratio| + 1` units of the exact multiple of the frequency asked for.
pub fn PhaseStep::scale(self : PhaseStep, ratio : FrequencyRatio) -> PhaseStep {
  step_of_turns(self.turns() * ratio.value)
}

///|
/// One frequency as a multiple of another: finite, so a step scaled by it
/// is finite.
#valtype
#derive(Eq, Compare, Debug)
struct FrequencyRatio {
  value : Double
}

///|
pub fn FrequencyRatio::FrequencyRatio(
  value : Double,
) -> FrequencyRatio raise DspValueError {
  guard is_finite(value) else { raise InvalidRatio(value) }
  { value, }
}

///|
/// One sample of `waveform` at the oscillator's phase, then one step.
pub fn Oscillator::tick_waveform(
  self : Oscillator,
  waveform~ : Waveform,
  step~ : PhaseStep,
) -> Float {
  let moved = self.move_read(step, 0)
  sample_at(waveform, self.advance(step), moved)
}

///|
/// Phase modulation: one sample read `phase_offset_turns` away from the
/// oscillator's phase (`i` radians is `i / 2π` turns), converted to Q0.32
/// as a step is, then a step. Only `step` advances the phase, so modulation
/// never accumulates in it. A non-finite offset reads nothing: that sample is
/// NaN, and only the phase moves. Reading with an offset is its own operation,
/// so an oscillator without modulation converts none (ADR-0044 decision 3).
pub fn Oscillator::tick_waveform_offset(
  self : Oscillator,
  waveform~ : Waveform,
  step~ : PhaseStep,
  phase_offset_turns~ : Float,
) -> Float {
  match units_of_turns(phase_offset_turns) {
    Some(offset) => {
      let moved = self.move_read(step, offset)
      sample_at(waveform, self.advance(step) + offset, moved)
    }
    None => {
      ignore(self.advance(step))
      @float.not_a_number
    }
  }
}

///|
fn clamp_osc_feedback(feedback_turns : Float) -> Float {
  if feedback_turns > 0.0 {
    if feedback_turns >= MAX_OSC_FEEDBACK_F {
      MAX_OSC_FEEDBACK_F
    } else {
      feedback_turns
    }
  } else {
    0.0
  }
}

///|
/// Self-feedback FM: one sample whose phase is shifted by `feedback_turns`
/// times the two-sample average of its own previous outputs
/// `(prev1 + prev2) * 0.5`. Averaging the last two outputs suppresses Nyquist
/// hunting while preserving classic brassy/woody/reedy harmonics and noisy
/// high-feedback transients. `feedback_turns` is clamped to `[0, MAX_OSC_FEEDBACK]`.
pub fn Oscillator::tick_waveform_feedback(
  self : Oscillator,
  waveform~ : Waveform,
  step~ : PhaseStep,
  feedback_turns~ : Float,
) -> Float {
  let fb = clamp_osc_feedback(feedback_turns)
  let offset_turns = fb * (0.5 : Float) * (self.prev1 + self.prev2)
  let sample = self.tick_waveform_offset(
    waveform~,
    step~,
    phase_offset_turns=offset_turns,
  )
  self.prev2 = self.prev1
  self.prev1 = if sample.is_finite() { sample } else { 0.0 }
  sample
}

///|
/// Combined external phase modulation and self-feedback FM.
pub fn Oscillator::tick_waveform_offset_feedback(
  self : Oscillator,
  waveform~ : Waveform,
  step~ : PhaseStep,
  phase_offset_turns~ : Float,
  feedback_turns~ : Float,
) -> Float {
  let fb = clamp_osc_feedback(feedback_turns)
  let total_offset = phase_offset_turns +
    fb * (0.5 : Float) * (self.prev1 + self.prev2)
  let sample = self.tick_waveform_offset(
    waveform~,
    step~,
    phase_offset_turns=total_offset,
  )
  self.prev2 = self.prev1
  self.prev1 = if sample.is_finite() { sample } else { 0.0 }
  sample
}

///|
/// One sample of a pulse in [-1, 1] that rises at phase 0 and falls at
/// `width`, then one step. At `PulseWidth::center()` it is the square; its
/// average is `2 * width - 1`.
///
/// The width may move at every sample. The falling edge is rounded for the
/// movement of the phase alone, so a width that moves about as fast as the
/// phase does leaves some wrong tones.
pub fn Oscillator::tick_pulse(
  self : Oscillator,
  step~ : PhaseStep,
  width~ : PulseWidth,
) -> Float {
  let moved = self.move_read(step, 0)
  pulse_at(self.advance(step), moved, width.units)
}

///|
/// The phase, which then moves by `step`.
fn Oscillator::advance(self : Oscillator, step : PhaseStep) -> UInt32 {
  let phase = self.phase
  self.phase = phase + step.units.reinterpret_as_uint()
  phase
}

///|
/// How many units, in [0, 2³¹], the read position moves in a sample: by
/// `step`, and by the change to `offset` from the last one.
fn Oscillator::move_read(
  self : Oscillator,
  step : PhaseStep,
  offset : UInt32,
) -> UInt32 {
  let moved = step.units.reinterpret_as_uint() + (offset - self.offset)
  self.offset = offset
  if moved > HALF_TURN {
    0U - moved
  } else {
    moved
  }
}

///|
/// Generate one sine sample and advance the oscillator state.
pub fn Oscillator::tick_sine(self : Oscillator, step~ : PhaseStep) -> Float {
  self.tick_waveform(waveform=Waveform::Sine, step~)
}

///|
/// One sine sample read `phase_offset_turns` away from the phase, then one
/// step, as `Oscillator::tick_waveform_offset`.
pub fn Oscillator::tick_sine_offset(
  self : Oscillator,
  step~ : PhaseStep,
  phase_offset_turns~ : Float,
) -> Float {
  self.tick_waveform_offset(waveform=Waveform::Sine, step~, phase_offset_turns~)
}

///|
/// Fill an output buffer with samples for the selected waveform, stepping
/// by `step` each sample.
pub fn Oscillator::fill_waveform(
  self : Oscillator,
  output : MutArrayView[Float],
  waveform~ : Waveform,
  step~ : PhaseStep,
) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick_waveform(waveform~, step~)
  }
}

///|
/// The waveform at a Q0.32 phase `x = phase / 2³²` turn, read `moved` units
/// from the last sample. Triangle rises from −1 to 1 over the first half turn
/// and falls back over the second. Saw is `2x − 1`, and square is 1 below half
/// a turn and −1 from it, each less its rounded edges. The ramps fold in
/// integers and round once, converting to `Float`, scaled exactly by a power
/// of two: within 2⁻²⁵ of the exact value, in [-1, 1].
fn sample_at(waveform : Waveform, phase : UInt32, moved : UInt32) -> Float {
  match waveform {
    Sine => @trig.sine_of_q32(phase)
    // 2x − 1 = (phase − 2³¹) / 2³¹: flipping the top bit subtracts 2³¹.
    Saw =>
      Float::from_int((phase ^ HALF_TURN).reinterpret_as_int()) *
      TWO_POW_MINUS_31 -
      poly_blep(phase, moved)
    Square => pulse_at(phase, moved, HALF_TURN)
    // 4x − 1 below half a turn, 3 − 4x from it: (t − 2³⁰) / 2³⁰ for t the
    // phase or its distance to a whole turn, at most 2³¹.
    Triangle => {
      let t = if phase < HALF_TURN { phase } else { 0U - phase }
      Float::from_int((t - QUARTER_TURN).reinterpret_as_int()) *
      TWO_POW_MINUS_30
    }
  }
}

///|
/// A pulse rising at phase 0 and falling at `width`.
fn pulse_at(phase : UInt32, moved : UInt32, width : UInt32) -> Float {
  let sharp : Float = if phase < width { 1.0 } else { -1.0 }
  sharp + poly_blep(phase, moved) - poly_blep(phase - width, moved)
}

///|
/// What rounding adds to a rising edge from -1 to 1 (the two-sample PolyBLEP
/// residual), in [-1, 1], `after` units past it (modulo a turn) when a sample
/// moves `moved` units: 0 at that distance or more from the edge.
/// Both distances to the edge are exact integers, so the side of the edge
/// is never misread; only their conversion to `Float` (beyond 2²⁴), their
/// ratio and the polynomial round.
fn poly_blep(after : UInt32, moved : UInt32) -> Float {
  if after < moved {
    let u = Float::from_uint(after) / Float::from_uint(moved)
    u + u - u * u - 1.0
  } else {
    let before = 0U - after
    if before < moved {
      let v : Float = 1.0 - Float::from_uint(before) / Float::from_uint(moved)
      v * v
    } else {
      0.0
    }
  }
}

///|
/// 2³¹ units: half a turn.
const HALF_TURN : UInt32 = 2147483648

///|
/// 2³⁰ units: a quarter turn.
const QUARTER_TURN : UInt32 = 1073741824

///|
const TWO_POW_MINUS_31 : Float = 4.656612873077393e-10

///|
const TWO_POW_MINUS_30 : Float = 9.313225746154785e-10
