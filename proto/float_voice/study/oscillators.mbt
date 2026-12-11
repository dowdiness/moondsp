// The comparison variants for the #458 candidates: the same phase
// arithmetic as `dsp`'s `Oscillator` read through a Double or Float
// polynomial, and a binary32 phase. They separate the effects of the sine
// approximation, of evaluating it in Float, and of the phase representation.

///|
/// The candidates' sine coefficients in `Double`.
const SINE_C1 : Double = 6.2831851600897104235

///|
const SINE_C3 : Double = -41.341655031463974819

///|
const SINE_C5 : Double = 81.601004075381308168

///|
const SINE_C7 : Double = -76.549782327534570915

///|
const SINE_C9 : Double = 39.536706244199512596

///|
/// `sin(2π·turns)` for `turns` in [-1/2, 1], folded in `Float` (both folds
/// exact, by Sterbenz) and read with the candidate polynomial.
pub fn sine_of_turns(turns : Float) -> Float {
  let u = if turns >= 0.5 { turns - 1.0 } else { turns }
  let u = if u > 0.25 {
    (0.5 : Float) - u
  } else if u < -0.25 {
    (-0.5 : Float) - u
  } else {
    u
  }
  @float_voice.sine_quarter(u)
}

///|
/// `sine_of_turns` in `Double`: the approximation alone, without binary32
/// rounding.
pub fn sine_of_turns_double(turns : Double) -> Double {
  let u = if turns >= 0.5 { turns - 1.0 } else { turns }
  let u = if u > 0.25 { 0.5 - u } else if u < -0.25 { -0.5 - u } else { u }
  let u2 = u * u
  u *
  (SINE_C1 + u2 * (SINE_C3 + u2 * (SINE_C5 + u2 * (SINE_C7 + u2 * SINE_C9))))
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
