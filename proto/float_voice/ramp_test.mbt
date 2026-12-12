// Ramp criteria: a ramp of N ticks lands exactly on its target on tick N,
// never moves away from it, never leaves the interval between its start and
// target, also after retargeting, and (migration.md) stays within 1e-6 of
// the ideal line for a normalized amplitude.

///|
#derive(Eq)
priv struct Level(Double)

///|
impl @study.PinnedSmoothable for Level with fn toward(current, target, keep) {
  Level(keep * current.0 + (1.0 - keep) * target.0)
}

///|
/// Whether `values`, the ticks of a ramp from `start`, move monotonically
/// toward `target`, stay between the two, and end exactly on `target`.
fn lands(values : Array[Float], start : Float, target : Float) -> Bool {
  let low = if start < target { start } else { target }
  let high = if start < target { target } else { start }
  let mut previous = start
  let mut ok = values.last() == Some(target)
  for value in values {
    ok = ok &&
      value >= low &&
      value <= high &&
      (if target >= start { value >= previous } else { value <= previous })
    previous = value
  }
  ok
}

///|
/// A ramp length from `bits`: 1 to 7 ticks, up to 4800, or up to 2²⁰.
fn ramp_ticks(bits : UInt32) -> Int32 {
  match bits % 3 {
    0 => (bits / 3 % 7 + 1).reinterpret_as_int()
    1 => (bits / 3 % 4800 + 1).reinterpret_as_int()
    _ => (bits / 3 % 1048576 + 1).reinterpret_as_int()
  }
}

///|
/// A value from -1000 to 1000 in thousandths, from `bits`.
fn ramp_value(bits : UInt32) -> Float {
  Float::from_double(
    ((bits % 2000001).reinterpret_as_int() - 1000000).to_double() / 1000.0,
  )
}

///|
test "a ramp lands on tick N, moves monotonically and stays between start and target, also after retargeting" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32, UInt32)) => {
    let (a, b, c, d) = input
    let ticks = ramp_ticks(a)
    let start = ramp_value(b)
    let first = ramp_value(c)
    let second = ramp_value(d)
    let ramp = @float_voice.Ramp(
      start,
      length=@float_voice.Ticks::of_count(ticks),
    )
    let partway = (d % ticks.reinterpret_as_uint()).reinterpret_as_int()
    ramp.set_target(first)
    let first_values = Array::makei(partway, _ => ramp.tick())
    let from = ramp.current()
    ramp.set_target(second)
    // A retarget starts from the value last played, or the start.
    let retargeted = ramp.current()
    let second_values = Array::makei(ticks, _ => ramp.tick())
    from == first_values.last().unwrap_or(start) &&
    retargeted == from &&
    (first == start || lands([..first_values, first], start, first)) &&
    (second == first || lands(second_values, from, second)) &&
    ramp.tick() == second
  })
}

///|
/// A ramp value from `bits`: usually from -1000 to 1000, sometimes near
/// binary32's limit, where a span overflows or `length · step` rounds past
/// the largest value.
fn ramp_target(bits : UInt32) -> Float {
  match bits % 8 {
    0 => 1.7014117e38
    1 => -1.7014117e38
    2 => 3.0e38
    3 => -3.0e38
    _ => ramp_value(bits / 8)
  }
}

///|
test "a retarget starts from the present value, or jumps where there is no line; retargeting to the same target changes nothing; between retargets a ramp moves monotonically and lands on its target after its length" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, Array[(UInt32, UInt32)])) => {
    let length = short_length(input.0)
    let start = ramp_target(input.1)
    let ramp = @float_voice.Ramp(
      start,
      length=@float_voice.Ticks::of_count(length),
    )
    // Hears every call but the repeated targets.
    let twin = @float_voice.Ramp(
      start,
      length=@float_voice.Ticks::of_count(length),
    )
    let mut ok = true
    let mut since = length
    let mut repeated_moving = false
    let mut jumped = false
    let mut landed = false
    for op in input.2 {
      let (kind, bits) = op
      match kind % 3 {
        0 => {
          repeated_moving = repeated_moving || since < length
          ramp.set_target(ramp.target())
        }
        1 => {
          let value = ramp_target(bits)
          let before = ramp.current()
          let moved = value != ramp.target()
          ramp.set_target(value)
          twin.set_target(value)
          let line = length > 0 && (value - before).is_finite()
          if moved {
            since = 0
          }
          jumped = jumped || (moved && !line && length > 0)
          ok = ok &&
            ramp.target() == value &&
            ramp.current() == (if !moved || line { before } else { value })
        }
        _ =>
          for
            _ in 0U..<(if bits % 8 == 0 { bits / 8 % 5100 } else { bits % 40 }) {
            let from = ramp.current()
            let target = ramp.target()
            let value = ramp.tick()
            since += 1
            landed = landed || (since == length && length > 0)
            ok = ok &&
              value == twin.tick() &&
              (if from <= target {
                value >= from && value <= target
              } else {
                value <= from && value >= target
              }) &&
              (since < length || value == target)
          }
      }
      ok = ok && ramp.current() == twin.current()
    }
    ok
    |> @qc.classify(repeated_moving, "same target while moving")
    |> @qc.classify(jumped, "jumped: no line")
    |> @qc.classify(landed, "landed after its length")
  })
}

///|
/// The largest gap between this ramp and `dsp`'s over a ramp of `ticks` from
/// `start` to `target`, in binary32 steps of the larger magnitude (2⁻²⁴ of it).
fn ramp_gap(
  ticks : Int32,
  start : Float,
  target : Float,
) -> Double raise @float_voice.InvalidSetting {
  let seconds = ticks.to_double() / RATE
  let production = @study.ParamRampPreC3(
    Level(start.to_double()),
    length=@math.ceil(seconds * RATE).to_int(),
  )
  let ramp = @float_voice.Ramp(
    start,
    length=@float_voice.Ticks::of_seconds(seconds, rate()),
  )
  production.set_target(Level(target.to_double()))
  ramp.set_target(target)
  let unit = start.abs().to_double().max(target.abs().to_double()) *
    5.9604644775390625e-8
  let mut worst = 0.0
  for _ in 0..<(ticks + 2) {
    worst = worst.max(
      (production.tick().0 - ramp.tick().to_double()).abs() / unit,
    )
  }
  worst
}

///|
test "a ramp follows the production ramp within 8 binary32 steps of its values' magnitude" {
  // `end - left·step` rounds the span, the step, the product and the
  // difference: up to 2 + 2 + 2 + 1 steps, and `dsp` drifts a little.
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, c) = input
    ramp_gap((a % 4800 + 1).reinterpret_as_int(), ramp_value(b), ramp_value(c)) <=
    8.0
  })
}

///|
test "a ramp can be more than 4 binary32 steps from the production ramp" {
  // The first criterion, 4 steps, held only for quickcheck's fixed seed.
  inspect(ramp_gap(3867, 549.712, -490.6), content="5.19168839014372")
}

///|
test "a ramp of 10^6 ticks stays within 1e-6 of the line" {
  // Not a power of two: over 2^20 ticks every value is exact in binary32,
  // so an accumulating ramp would pass too (it is 9.5e-3 off here).
  let ticks = 1000000
  let ramp = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(ticks))
  ramp.set_target(1.0)
  let mut worst = 0.0
  for k in 1..<=ticks {
    worst = worst.max(
      (ramp.tick().to_double() - k.to_double() / ticks.to_double()).abs(),
    )
  }
  assert_true(worst <= 1.0e-6)
}
