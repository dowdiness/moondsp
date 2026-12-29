///|
/// Float-native, zero-allocation exponential pitch-ratio vibrato primitive.
/// Uses a Q0.32 phase accumulator (`@trig.sine_of_q32`) and an IEEE-754
/// exponent + degree-6 Horner polynomial `2^x` approximation (< 0.001 cents
/// error across [-24, +24] semitones) with a `depth == 0.0` unity fast-path.

///|
/// Default vibrato LFO rate in Hz when `.vib(depth)` omits a rate.
pub const DEFAULT_VIBRATO_RATE : Double = 5.5

///|
const INV_12_F : Float = 0.08333333333333333

///|
const EXP2_C1 : Float = 0.6931471805599453

///|
const EXP2_C2 : Float = 0.24022650695910072

///|
const EXP2_C3 : Float = 0.05550410866482158

///|
const EXP2_C4 : Float = 0.009618129107628477

///|
const EXP2_C5 : Float = 0.0013333558146428443

///|
const EXP2_C6 : Float = 0.00015403530393381608

///|
/// Fast, zero-allocation `2^x` in `Float` via IEEE-754 exponent scaling and a
/// degree-6 Taylor polynomial on `[-0.5, 0.5]` (max relative error ~1.6e-7).
pub fn fast_exp2_f(x : Float) -> Float {
  guard x.is_finite() else { return Float::from_double(@double.not_a_number) }
  if x < -126.0 {
    return 0.0
  }
  let clamped : Float = if x > 127.0 { 127.0 } else { x }
  let k = clamped.round().to_int()
  let f = clamped - Float::from_int(k)
  let poly : Float = 1.0 +
    f *
    (
      EXP2_C1 +
      f *
      (EXP2_C2 + f * (EXP2_C3 + f * (EXP2_C4 + f * (EXP2_C5 + f * EXP2_C6))))
    )
  let pow2_k = Float::reinterpret_from_int((k + 127) << 23)
  pow2_k * poly
}

///|
/// Convert a pitch offset in semitones to an exact frequency ratio `2^(s/12)`.
pub fn semitones_to_ratio_f(semitones : Float) -> Float {
  fast_exp2_f(semitones * INV_12_F)
}

///|
fn clamp_rate_hz(rate_hz : Double, sample_rate : SampleRate) -> PhaseStep {
  if is_finite(rate_hz) && rate_hz > 0.0 {
    PhaseStep::assume_valid_hz(rate_hz, sample_rate)
  } else {
    PhaseStep::from_float_turns(0.0)
  }
}

///|
fn clamp_depth_f(depth_semitones : Double) -> Float {
  if is_finite(depth_semitones) && depth_semitones > 0.0 {
    Float::from_double(depth_semitones)
  } else {
    0.0
  }
}

///|
/// Stateful per-voice pitch-ratio vibrato generator.
pub struct Vibrato {
  mut phase : UInt32
  mut step : PhaseStep
  mut depth_semitones : Float
}

///|
pub fn Vibrato::Vibrato(
  rate_hz~ : Double = DEFAULT_VIBRATO_RATE,
  depth_semitones~ : Double = 0.0,
  sample_rate~ : SampleRate,
) -> Vibrato {
  {
    phase: 0U,
    step: clamp_rate_hz(rate_hz, sample_rate),
    depth_semitones: clamp_depth_f(depth_semitones),
  }
}

///|
/// True when vibrato produces an exact unity ratio (`1.0`).
pub fn Vibrato::is_unity(self : Vibrato) -> Bool {
  self.depth_semitones == 0.0
}

///|
/// Reset LFO phase to zero.
pub fn Vibrato::reset(self : Vibrato) -> Unit {
  self.phase = 0U
}

///|
pub fn Vibrato::set_rate(
  self : Vibrato,
  rate_hz : Double,
  sample_rate : SampleRate,
) -> Unit {
  self.step = clamp_rate_hz(rate_hz, sample_rate)
}

///|
pub fn Vibrato::set_depth(self : Vibrato, depth_semitones : Double) -> Unit {
  self.depth_semitones = clamp_depth_f(depth_semitones)
}

///|
/// Advance one sample and return the pitch multiplier `2^(semitones / 12)`.
pub fn Vibrato::tick_ratio(self : Vibrato) -> Float {
  if self.depth_semitones == 0.0 {
    return 1.0
  }
  let s = @trig.sine_of_q32(self.phase)
  self.phase = self.phase + self.step.units.reinterpret_as_uint()
  semitones_to_ratio_f(s * self.depth_semitones)
}

///|
/// Fill `output[from..<until]` with pitch-ratio samples (`1.0` when `is_unity()`).
pub fn Vibrato::fill_ratio(
  self : Vibrato,
  output : AudioBuffer,
  from~ : Int32 = 0,
  until~ : Int32 = output.length(),
) -> Unit {
  if self.depth_semitones == 0.0 {
    for i in from..<until {
      output.set(i, 1.0)
    }
    return
  }
  for i in from..<until {
    output.set(i, self.tick_ratio())
  }
}
