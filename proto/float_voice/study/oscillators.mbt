// The comparison variants for the #458 candidates, each one change from the
// last: `dsp`'s `Oscillator` phase read through the candidate polynomial in
// `Double` (the sine approximation alone), then folded in `Double` and read
// by the `Float` polynomial (evaluation in Float alone), and a binary32
// phase. With the Q0.32 candidate this separates the sine approximation,
// evaluating it in Float, and the phase representation.

///|
/// The candidates' sine coefficients, the binary32 values exactly, in
/// `Double`: the candidate polynomial evaluated without binary32 rounding.
const SINE_C1 : Double = 6.283185005187988

///|
const SINE_C3 : Double = -41.34165573120117

///|
const SINE_C5 : Double = 81.60100555419922

///|
const SINE_C7 : Double = -76.5497817993164

///|
const SINE_C9 : Double = 39.536705017089844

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
/// `sine_of_turns` in `Double`: the candidate polynomial without binary32
/// rounding of its argument or its arithmetic.
pub fn sine_of_turns_double(turns : Double) -> Double {
  let u = fold_turns_double(turns)
  let u2 = u * u
  u *
  (SINE_C1 + u2 * (SINE_C3 + u2 * (SINE_C5 + u2 * (SINE_C7 + u2 * SINE_C9))))
}

///|
/// `turns` in [-1/2, 1] folded into [-1/4, 1/4] with the same sine, in
/// `Double`.
fn fold_turns_double(turns : Double) -> Double {
  let u = if turns >= 0.5 { turns - 1.0 } else { turns }
  if u > 0.25 {
    0.5 - u
  } else if u < -0.25 {
    -0.5 - u
  } else {
    u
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
/// The same `Double` phase, folded in `Double` and narrowed only then, read
/// with the `Float` polynomial: the effect of evaluating the sine in Float.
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
  let out = @float_voice.sine_quarter(
    Float::from_double(fold_turns_double(phase)),
  )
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
