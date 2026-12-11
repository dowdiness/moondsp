///|
/// Odd minimax polynomial for `sin(2π·u)` on `u` in [-1/4, 1/4], rounded to
/// binary32: `u·(C1 + u²·(C3 + u²·(C5 + u²·(C7 + u²·C9))))`. Its error in
/// exact arithmetic is at most 3.34e-9 (Remez fit; see
/// docs/performance/float-study/voice.md); evaluated in `Float` the rounding
/// dominates, at most 2.05e-7.
const SINE_C1 : Float = 6.2831851600897104235

///|
const SINE_C3 : Float = -41.341655031463974819

///|
const SINE_C5 : Float = 81.601004075381308168

///|
const SINE_C7 : Float = -76.549782327534570915

///|
const SINE_C9 : Float = 39.536706244199512596

///|
/// `sin(2π·u)` for `u` in [-1/4, 1/4]: ten `Float` operations, no range
/// reduction, call or allocation. NaN gives NaN.
pub fn sine_quarter(u : Float) -> Float {
  let u2 = u * u
  u *
  (SINE_C1 + u2 * (SINE_C3 + u2 * (SINE_C5 + u2 * (SINE_C7 + u2 * SINE_C9))))
}

///|
/// `sin(2π·phase/2³²)` for a Q0.32 phase. Read as a signed fraction of a
/// turn and folded into [-1/4, 1/4] in integers, the only rounding before
/// the polynomial is one Int-to-Float conversion (relative 2⁻²⁴).
pub fn sine_of_q32(phase : UInt32) -> Float {
  let s = phase.reinterpret_as_int()
  let s = if s > QUARTER_TURN {
    HALF_TURN_MINUS_ONE - s + 1
  } else if s < -QUARTER_TURN {
    -HALF_TURN_MINUS_ONE - 1 - s
  } else {
    s
  }
  sine_quarter(Float::from_int(s) * UNIT_TURNS)
}

///|
/// 2³⁰ units: a quarter turn.
const QUARTER_TURN : Int32 = 1073741824

///|
/// 2³¹ − 1 units; half a turn, 2³¹, does not fit in `Int`.
const HALF_TURN_MINUS_ONE : Int32 = 2147483647

///|
/// 2⁻³² turn: one unit.
const UNIT_TURNS : Float = 2.3283064365386963e-10
