///|
/// A finite binary32 value from `bits`: often an edge (0, ±1, half the
/// largest value, a value near 0), otherwise a signed magnitude from 1e-30
/// to 1.7e38.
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
/// A length from `bits`: half the time above 2²² samples, up to 2³¹ − 1,
/// otherwise 1 to 2²².
fn segment_ticks(bits : UInt64) -> Int32 {
  if bits % 2UL == 0UL {
    (4194305UL + (bits >> 1) % 2143289343UL).to_int()
  } else {
    (1UL + (bits >> 1) % 4194304UL).to_int()
  }
}

///|
test "a segment's values stay between its ends, are monotone and end on its end, at any length" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64, UInt64, (UInt64, UInt64))) => {
      let (from_bits, end_bits, ticks_bits, (a_bits, b_bits)) = input
      let from = segment_value(from_bits)
      let end = segment_value(end_bits)
      // A span beyond binary32 range has no line; callers rest instead.
      guard (end - from).is_finite() else { return true }
      let ticks = segment_ticks(ticks_bits)
      // The bound holds for normal steps; a step below 2⁻¹²⁶ rounds by an
      // absolute amount instead (see `Segment::start`).
      let step = (end - from) / Float::from_int(ticks)
      guard step == 0.0 || step.abs() >= 1.17549435e-38 else { return true }
      let segment = Segment::resting(0.0)
      segment.start(from, end, ticks)
      let low = from.min(end)
      let high = from.max(end)
      let first = segment.tick()
      // Two later points, `later` ticks left at most `earlier`.
      let earlier = (a_bits % ticks.to_uint64()).to_int()
      let later = (b_bits % (earlier.to_uint64() + 1UL)).to_int()
      segment.left = earlier
      let at_earlier = segment.value()
      segment.left = later
      let at_later = segment.value()
      segment.left = 1
      let last = segment.tick()
      let toward_end = if end >= from {
        at_earlier <= at_later
      } else {
        at_earlier >= at_later
      }
      first.is_finite() &&
      first >= low &&
      first <= high &&
      at_earlier >= low &&
      at_earlier <= high &&
      toward_end &&
      last == end
    },
    max_success=20000,
  )
}
