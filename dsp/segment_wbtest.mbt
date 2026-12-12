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
/// up to 2³¹ − 1 (so the band up to 2²⁴, where lines first pass their
/// start, is drawn often), otherwise 1 to 2²².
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
test "a line's values are monotone, end on its end, stay near the exact line, and stay between its ends up to 5,592,405 ticks, past its start by less than 2^-20 of the span beyond" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64, UInt64, UInt64)) => {
      let (from_bits, end_bits, ticks_bits, point_bits) = input
      let from = segment_value(from_bits)
      let end = segment_value(end_bits)
      let span = end.to_double() - from.to_double()
      // The bounds take a span below 2¹²⁷ and a normal step (see `Segment`).
      guard span.abs() < 1.7014118346046923e38 else { return true }
      let ticks = segment_ticks(ticks_bits)
      let step = (end - from) / Float::from_int(ticks)
      guard step == 0.0 || step.abs() >= 1.17549435e-38 else { return true }
      // How far a value may lie past the start: none up to 5,592,405 ticks.
      let slack = if ticks <= 5592405 {
        0.0
      } else {
        span.abs() * 9.5367431640625e-7
      }
      // Roundings of the span and of values the size of the ends: a binary32
      // model of these lines stays within half of this, a line whose step is
      // shortened toward its end (1 − 2⁻²¹) passes it at its first tick.
      let near = 5.9604644775390625e-8 *
        (
          2.0 * from.abs().to_double().max(end.abs().to_double()) +
          3.0 * span.abs()
        )
      let segment = Segment::resting(0.0)
      segment.start(from, end, ticks)
      let rising = end >= from
      let fits = (value : Float, played : Int32) => {
        let past_start = if rising {
          from.to_double() - value.to_double()
        } else {
          value.to_double() - from.to_double()
        }
        let past_end = if rising { value > end } else { value < end }
        let exact = from.to_double() +
          span * played.to_double() / ticks.to_double()
        past_start <= slack &&
        !past_end &&
        (value.to_double() - exact).abs() <= near
      }
      let first = segment.tick()
      // A point inside the line, `inside` ticks left after it.
      let inside = if ticks > 2 {
        (point_bits % (ticks - 2).to_uint64()).to_int() + 1
      } else {
        ticks - 1
      }
      segment.left = inside
      let middle = segment.value()
      segment.left = 1
      let last = segment.tick()
      let ordered = if rising {
        first <= middle && middle <= last
      } else {
        first >= middle && middle >= last
      }
      fits(first, 1) && fits(middle, ticks - inside) && ordered && last == end
    },
    max_success=20000,
  )
}
