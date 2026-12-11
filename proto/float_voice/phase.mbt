///|
/// A phase step in Q0.32: two's-complement turns per sample over 2³², so the
/// step folds into [-1/2, 1/2) by wrapping, exactly as `dsp`'s `PhaseStep`
/// folds a whole number of turns away. At sample rate `sr` the frequency
/// grid is `sr / 2³²` Hz (11.2 µHz at 48 kHz); rounding to it errs by at
/// most half that.
#valtype
#derive(Eq, Compare, Debug)
pub struct StepQ32 {
  priv q : Int32
}

///|
/// The step of `turns` per sample, rounded to the nearest Q0.32 unit.
/// `turns` must be finite: prepare it where `PhaseStep` validates Hz.
/// Done once per retune, in `Double`.
pub fn StepQ32::from_turns(turns : Double) -> StepQ32 {
  guard !turns.is_nan() && !turns.is_inf() else {
    abort("not a finite phase step")
  }
  let fraction = turns - @math.floor(turns)
  { q: (fraction * TWO_POW_32).round().to_int64().to_int(), }
}

///|
/// The step of `turns` per sample, for a step computed on the audio path in
/// `Float` (a ramped or bent pitch). Within [-1/2, 1/2) this is one multiply
/// and one conversion, exact to 2⁻³² turn, with no `Double`; a step outside
/// is first folded in `Float`. NaN or an infinity gives a zero step, so the
/// phase holds, as a graph oscillator's phase does at a non-finite
/// frequency.
pub fn StepQ32::from_turns_float(turns : Float) -> StepQ32 {
  if turns >= -0.5 && turns < 0.5 {
    { q: (turns * TWO_POW_32_F).to_int(), }
  } else {
    let fraction = turns - turns.floor()
    let folded = if fraction >= 0.5 { fraction - 1.0 } else { fraction }
    // `to_int` takes NaN to 0.
    { q: (folded * TWO_POW_32_F).to_int(), }
  }
}

///|
/// The step in turns per sample, in [-1/2, 1/2).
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
/// An oscillator with a Q0.32 phase: it wraps by overflowing, so it never
/// stalls on a nonzero step, has no `floor`, and reads its sine with
/// `sine_of_q32`. The candidate representation for #458.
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
/// The phase in turns, in [0, 1).
pub fn OscQ32::phase(self : OscQ32) -> Double {
  self.phase.to_double() / TWO_POW_32
}

///|
/// Set the phase to `units` / 2³² turns.
pub fn OscQ32::set_phase_units(self : OscQ32, units : UInt32) -> Unit {
  self.phase = units
}

///|
pub fn OscQ32::copy_state_from(self : OscQ32, source : OscQ32) -> Unit {
  self.phase = source.phase
}

///|
/// One sine sample read `phase_offset_turns` away from the phase, then one
/// step, as `dsp`'s `Oscillator::tick_sine`: the offset is not stored, and a
/// non-finite offset makes only this sample NaN.
pub fn OscQ32::tick_sine(
  self : OscQ32,
  step~ : StepQ32,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let out = if phase_offset_turns == 0.0 {
    sine_of_q32(self.phase)
  } else {
    match offset_units(phase_offset_turns) {
      Some(units) => sine_of_q32(self.phase + units)
      None => phase_offset_turns - phase_offset_turns
    }
  }
  self.phase = self.phase + step.q.reinterpret_as_uint()
  out
}

///|
/// `offset` turns as Q0.32 units modulo 2³², or `None` for NaN or an
/// infinity. Below 1/2 turn the conversion keeps 2⁻³² turn; above, the
/// binary32 offset has no bits below 2⁻²⁴ turn, so both are exact up to
/// truncation below 2⁻³² turn.
fn offset_units(offset : Float) -> UInt32? {
  let magnitude = offset.abs()
  if magnitude < 0.5 {
    Some((offset * TWO_POW_32_F).to_int().reinterpret_as_uint())
  } else if magnitude < 128.0 {
    Some((offset * TWO_POW_24_F).to_int().reinterpret_as_uint() << 8)
  } else if magnitude <= @float.max_value {
    let fraction = offset - offset.trunc()
    Some((fraction * TWO_POW_24_F).to_int().reinterpret_as_uint() << 8)
  } else {
    None
  }
}

///|
/// An oscillator with a binary32 phase in [0, 1) and a binary32 step, read
/// with `sine_of_turns`. A counterexample candidate: a step below half the
/// phase's spacing is lost.
pub struct OscFloat {
  priv mut phase : Float
}

///|
pub fn OscFloat::OscFloat() -> OscFloat {
  { phase: 0.0, }
}

///|
pub fn OscFloat::phase(self : OscFloat) -> Float {
  self.phase
}

///|
pub fn OscFloat::set_phase(self : OscFloat, phase : Float) -> Unit {
  self.phase = phase
}

///|
/// As `OscQ32::tick_sine`, in `Float`; `step` is in [-1/2, 1/2).
pub fn OscFloat::tick_sine(
  self : OscFloat,
  step~ : Float,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let out = sine_of_turns(read_phase_float(self.phase, phase_offset_turns))
  let next = self.phase + step
  self.phase = if next >= 1.0 {
    next - 1.0
  } else if next < 0.0 {
    let wrapped = next + 1.0
    if wrapped >= 1.0 {
      0.0
    } else {
      wrapped
    }
  } else {
    next
  }
  out
}

///|
fn read_phase_float(phase : Float, offset : Float) -> Float {
  if offset == 0.0 {
    return phase
  }
  let fraction = if offset.abs() >= 1.0 {
    offset - offset.trunc()
  } else {
    offset
  }
  let read = phase + fraction
  if read >= 1.0 {
    read - 1.0
  } else if read < 0.0 {
    read + 1.0
  } else {
    read
  }
}

///|
/// `dsp`'s `Oscillator` phase arithmetic, copied unchanged (`advance_phase`,
/// `read_phase`, `wrap_phase` at main 3d8386a), read with the `Double`
/// polynomial: the effect of the sine approximation alone.
pub struct OscDoublePoly {
  priv mut phase : Double
}

///|
pub fn OscDoublePoly::OscDoublePoly() -> OscDoublePoly {
  { phase: 0.0, }
}

///|
pub fn OscDoublePoly::phase(self : OscDoublePoly) -> Double {
  self.phase
}

///|
pub fn OscDoublePoly::set_phase(self : OscDoublePoly, phase : Double) -> Unit {
  self.phase = phase
}

///|
/// `step` is `PhaseStep::turns()`.
pub fn OscDoublePoly::tick_sine(
  self : OscDoublePoly,
  step~ : Double,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let phase = read_phase_double(self.phase, phase_offset_turns)
  let out = sine_of_turns_double(phase)
  self.phase = advance_phase_double(self.phase, step)
  Float::from_double(out)
}

///|
/// The same `Double` phase, narrowed once after wrapping and read with the
/// `Float` polynomial: migration.md step 2's "D phase, F sine".
pub struct OscDoubleNarrow {
  priv mut phase : Double
}

///|
pub fn OscDoubleNarrow::OscDoubleNarrow() -> OscDoubleNarrow {
  { phase: 0.0, }
}

///|
pub fn OscDoubleNarrow::phase(self : OscDoubleNarrow) -> Double {
  self.phase
}

///|
pub fn OscDoubleNarrow::set_phase(
  self : OscDoubleNarrow,
  phase : Double,
) -> Unit {
  self.phase = phase
}

///|
pub fn OscDoubleNarrow::tick_sine(
  self : OscDoubleNarrow,
  step~ : Double,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let phase = read_phase_double(self.phase, phase_offset_turns)
  let out = sine_of_turns(Float::from_double(phase))
  self.phase = advance_phase_double(self.phase, step)
  out
}

///|
fn read_phase_double(phase : Double, phase_offset_turns : Float) -> Double {
  if phase_offset_turns == 0.0 {
    phase
  } else {
    let offset = phase_offset_turns.to_double()
    let fraction = if offset.abs() >= 1.0 {
      offset - offset.trunc()
    } else {
      offset
    }
    wrap_phase_double(phase + fraction)
  }
}

///|
fn wrap_phase_double(phase : Double) -> Double {
  guard phase >= 1.0 || phase < 0.0 else { return phase }
  let wrapped = phase - @math.floor(phase)
  if wrapped >= 1.0 {
    0.0
  } else {
    wrapped
  }
}

///|
fn advance_phase_double(phase : Double, step : Double) -> Double {
  let next = phase + step
  if next >= 1.0 {
    next - 1.0
  } else if next < 0.0 {
    let wrapped = next + 1.0
    if wrapped >= 1.0 {
      0.0
    } else {
      wrapped
    }
  } else {
    next
  }
}
