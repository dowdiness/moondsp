///|
/// A finite binary32 value from `bits`: often an edge (0, ±1, half the
/// largest value), otherwise a signed magnitude from 1e-30 to 1.7e38.
fn segment_value(bits : UInt64) -> Float {
  let half_max : Float = 1.7014117e38
  match bits % 8UL {
    0UL => 0.0
    1UL => 1.0
    2UL => -1.0
    3UL => half_max
    4UL => -half_max
    _ => {
      let exponent = ((bits >> 3) % 6900UL).to_double() / 100.0 - 30.0
      let sign = if (bits >> 20) % 2UL == 0UL { 1.0 } else { -1.0 }
      let magnitude = @math.pow(10.0, exponent).min(1.7e38)
      Float::from_double(sign * magnitude)
    }
  }
}

///|
/// A length from `bits`: three times in four above 2²² ticks, log-uniform
/// up to 2³¹ − 1 (so the band up to 2²⁴, where single lines first leave
/// their ends, is drawn often), otherwise 1 to 2²².
fn segment_ticks(bits : UInt64) -> Int32 {
  if bits % 4UL == 0UL {
    (1UL + (bits >> 2) % 4194304UL).to_int()
  } else {
    let octave = 22 + ((bits >> 2) % 9UL).to_int()
    let low = 1UL << octave
    let span = if octave == 30 { 1073741823UL } else { low }
    (low + 1UL + (bits >> 6) % span).to_int()
  }
}

///|
test "a line's values stay between its ends, are monotone, end on its end and stay near the exact line, at any length" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64, UInt64, UInt64)) => {
      let (from_bits, end_bits, ticks_bits, point_bits) = input
      let from = segment_value(from_bits)
      let end = segment_value(end_bits)
      // A span beyond binary32 range has no line; callers rest instead.
      guard (end - from).is_finite() else { return true }
      let ticks = segment_ticks(ticks_bits)
      // The bounds hold for normal steps; a step below 2⁻¹²⁶ rounds by an
      // absolute amount instead (see `Segment`).
      let step = (end - from) / Float::from_int(ticks)
      guard step == 0.0 || step.abs() >= 1.17549435e-38 else { return true }
      let low = from.min(end)
      let high = from.max(end)
      let span = end.to_double() - from.to_double()
      // Roundings of the span and of values the size of the ends: a binary32
      // model of these pieces stays within half of this, a line whose step
      // is shortened toward its end (1 − 2⁻²¹) passes it at its first tick,
      // and a misplaced breakpoint is off by a share of the span.
      let limit = 5.9604644775390625e-8 *
        (
          2.0 * from.abs().to_double().max(end.abs().to_double()) +
          3.0 * span.abs()
        )
      let segment = Segment::resting(0.0)
      segment.start(from, end, ticks)
      let mut done = 0
      let mut previous = from
      let mut ok = true
      let mut point = point_bits
      // Each value is checked where it is played: in order, inside the
      // ends, toward the end, and near `from + span · k / ticks`.
      let check = (value : Float, played : Int32) => {
        let exact = from.to_double() +
          span * played.to_double() / ticks.to_double()
        ok = ok &&
          value >= low &&
          value <= high &&
          (if end >= from { value >= previous } else { value <= previous }) &&
          (value.to_double() - exact).abs() <= limit
        previous = value
      }
      while ok {
        let piece = segment.ticks
        check(segment.tick(), done + 1)
        if piece > 2 {
          // A point inside the piece, `inside` ticks left after it.
          let inside = (point % (piece - 2).to_uint64()).to_int() + 1
          point = point / 7UL + 0x9E3779B97F4A7C15UL
          segment.left = inside
          check(segment.value(), done + piece - inside)
        }
        segment.left = 1
        check(segment.tick(), done + piece)
        done = done + piece
        guard segment.next_piece() else { break }
      }
      ok && done == ticks && previous == end
    },
    max_success=3000,
  )
}
