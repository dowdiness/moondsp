///|
/// Odd minimax polynomial for `sin(2π·u)` on `u` in [-1/4, 1/4]:
/// `u·(C1 + u²·(C3 + u²·(C5 + u²·(C7 + u²·C9))))`. Its error in exact
/// arithmetic is at most 3.34e-9 (Remez fit; see
/// docs/performance/float-study/voice.md). In `Float` the evaluation rounding
/// dominates: at most 2.05e-7 over every binary32 turn in [0, 1).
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
const SINE_F1 : Float = 6.2831851600897104235

///|
const SINE_F3 : Float = -41.341655031463974819

///|
const SINE_F5 : Float = 81.601004075381308168

///|
const SINE_F7 : Float = -76.549782327534570915

///|
const SINE_F9 : Float = 39.536706244199512596

///|
/// `sin(2π·u)` for `u` in [-1/4, 1/4], in `Float`. No range reduction, call
/// or allocation; NaN gives NaN.
pub fn sine_quarter(u : Float) -> Float {
  let u2 = u * u
  u *
  (SINE_F1 + u2 * (SINE_F3 + u2 * (SINE_F5 + u2 * (SINE_F7 + u2 * SINE_F9))))
}

///|
/// `sin(2π·turns)` for `turns` in [-1/2, 1], in `Float`. Both folds are
/// exact in binary32 (Sterbenz), so only the polynomial rounds. NaN gives NaN.
pub fn sine_of_turns(turns : Float) -> Float {
  let u = if turns >= 0.5 { turns - 1.0 } else { turns }
  let u = if u > 0.25 {
    (0.5 : Float) - u
  } else if u < -0.25 {
    (-0.5 : Float) - u
  } else {
    u
  }
  sine_quarter(u)
}

///|
/// `sine_of_turns` with the same coefficients and folds in `Double`: the
/// approximation alone, without binary32 rounding.
pub fn sine_of_turns_double(turns : Double) -> Double {
  let u = if turns >= 0.5 { turns - 1.0 } else { turns }
  let u = if u > 0.25 { 0.5 - u } else if u < -0.25 { -0.5 - u } else { u }
  let u2 = u * u
  u *
  (SINE_C1 + u2 * (SINE_C3 + u2 * (SINE_C5 + u2 * (SINE_C7 + u2 * SINE_C9))))
}

///|
/// `sin(2π·phase/2³²)` for a Q0.32 phase. The phase is read as a signed
/// fraction of a turn and folded into [-1/4, 1/4] in integers, so the only
/// rounding before the polynomial is one Int32-to-Float conversion (relative
/// 2⁻²⁴, at most 2⁻²⁷ turn).
pub fn sine_of_q32(phase : UInt32) -> Float {
  let s = phase.reinterpret_as_int()
  let s = if s > QUARTER_Q32 {
    HALF_Q32_MINUS_ONE - s + 1
  } else if s < -QUARTER_Q32 {
    -HALF_Q32_MINUS_ONE - 1 - s
  } else {
    s
  }
  sine_quarter(Float::from_int(s) * Q32_TURN)
}

///|
/// 2³⁰: a quarter turn in Q0.32.
const QUARTER_Q32 : Int32 = 1073741824

///|
/// 2³¹ − 1; 2³¹ itself does not fit in `Int`.
const HALF_Q32_MINUS_ONE : Int32 = 2147483647

///|
/// 2⁻³² turn: one Q0.32 unit.
const Q32_TURN : Float = 2.3283064365386963e-10
