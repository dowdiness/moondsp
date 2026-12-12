///|
/// A phase step in Q0.32: two's-complement turns per sample over 2³², so a
/// step folds into [-1/2, 1/2) by wrapping, as `dsp`'s `PhaseStep` folds
/// whole turns away. Both conversions truncate toward zero modulo 2³²: the
/// step plays at most one unit, `sr / 2³²` Hz (11.2 µHz at 48 kHz), slower
/// than asked, and a step under one unit is zero.
#valtype
#derive(Eq, Compare, Debug)
pub struct StepQ32 {
  priv q : Int32
}

///|
/// The step of `turns` per sample, prepared outside the render path in
/// `Double`; refused unless `turns` is finite, as `PhaseStep` requires of Hz.
pub fn StepQ32::from_turns(turns : Double) -> StepQ32 raise InvalidSetting {
  guard !turns.is_nan() && !turns.is_inf() else { raise NotFinite }
  let q = if turns.abs() < 0.5 {
    (turns * TWO_POW_32).to_int()
  } else {
    // Exact; |fraction| < 1, so the product fits Int64 and wraps to 32 bits.
    let fraction = turns - turns.trunc()
    (fraction * TWO_POW_32).to_int64().to_int()
  }
  { q, }
}

///|
/// The step of `turns` per sample computed on the audio path in `Float` (a
/// ramped or bent pitch), by the same rule as `from_turns`. NaN or an
/// infinity is a zero step, so the phase holds, as a graph oscillator's
/// does at a non-finite frequency.
pub fn StepQ32::from_turns_float(turns : Float) -> StepQ32 {
  match units_of_turns(turns) {
    Some(units) => { q: units.reinterpret_as_int(), }
    None => { q: 0, }
  }
}

///|
/// `turns` as Q0.32 units modulo 2³², truncated toward zero, or `None` for
/// NaN or an infinity. Below half a turn the product keeps 2⁻³² turn; from
/// half a turn up a binary32 value has no bits below 2⁻²⁴ turn, so its whole
/// number of 2⁻²⁴ turns is exact, and only its low 24 bits matter. Every
/// conversion is to a value the branch has shown to be within `Int`, so none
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
/// The step in turns per sample, in [-1/2, 1/2), exactly.
pub fn StepQ32::turns(self : StepQ32) -> Double {
  self.q.to_double() / TWO_POW_32
}

///|
/// The Q0.32 units of this step.
pub fn StepQ32::units(self : StepQ32) -> Int32 {
  self.q
}

///|
/// The step `units` / 2³² turns per sample.
pub fn StepQ32::of_units(units : Int32) -> StepQ32 {
  { q: units, }
}

///|
const TWO_POW_32 : Double = 4294967296.0

///|
const TWO_POW_32_F : Float = 4294967296.0

///|
const TWO_POW_24_F : Float = 16777216.0

///|
/// A sine oscillator with a Q0.32 phase. The phase wraps by overflowing: a
/// nonzero step always moves it, and nothing folds or calls `floor`.
pub struct OscQ32 {
  priv mut phase : UInt32
}

///|
pub fn OscQ32::OscQ32() -> OscQ32 {
  { phase: 0, }
}

///|
pub fn OscQ32::reset(self : OscQ32) -> Unit {
  self.phase = 0
}

///|
/// The phase as Q0.32 units.
pub fn OscQ32::phase_units(self : OscQ32) -> UInt32 {
  self.phase
}

///|
/// The phase in turns, in [0, 1), exactly.
pub fn OscQ32::phase(self : OscQ32) -> Double {
  self.phase.to_double() / TWO_POW_32
}

///|
pub fn OscQ32::set_phase_units(self : OscQ32, units : UInt32) -> Unit {
  self.phase = units
}

///|
pub fn OscQ32::copy_state_from(self : OscQ32, source : OscQ32) -> Unit {
  self.phase = source.phase
}

///|
/// One sine sample at the phase, then one step.
pub fn OscQ32::tick_sine(self : OscQ32, step~ : StepQ32) -> Float {
  let phase = self.phase
  self.phase = phase + step.q.reinterpret_as_uint()
  sine_of_q32(phase)
}

///|
/// One sine sample read `phase_offset_turns` away from the phase, then one
/// step, as `dsp`'s `Oscillator::tick_sine` with an offset: the offset is
/// not stored, and a non-finite offset makes only this sample NaN.
pub fn OscQ32::tick_sine_offset(
  self : OscQ32,
  step~ : StepQ32,
  phase_offset_turns~ : Float,
) -> Float {
  let phase = self.phase
  self.phase = phase + step.q.reinterpret_as_uint()
  match units_of_turns(phase_offset_turns) {
    Some(units) => sine_of_q32(phase + units)
    None => phase_offset_turns - phase_offset_turns
  }
}
