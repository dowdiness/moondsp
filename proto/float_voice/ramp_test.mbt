// Ramp criteria: a ramp of N ticks lands exactly on its target on tick N,
// never moves away from it, never leaves the interval between its start and
// target, also after retargeting, and (migration.md) stays within 1e-6 of
// the ideal line for a normalized amplitude.

///|
#derive(Eq)
priv struct Level(Double)

///|
impl @dsp.Smoothable for Level with fn toward(current, target, keep) {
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
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, UInt32)) => {
    try {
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
      let second_values = Array::makei(ticks, _ => ramp.tick())
      (first == start || lands([..first_values, first], start, first)) &&
      (second == first || lands(second_values, from, second)) &&
      ramp.tick() == second
    } catch {
      _ => false
    }
  })
}

///|
test "zero, one and two tick ramps; the same target does not restart" {
  let zero = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(0))
  zero.set_target(1.0)
  inspect(zero.current(), content="1")
  let one = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(1))
  one.set_target(1.0)
  inspect(one.current(), content="0")
  inspect(one.tick(), content="1")
  inspect(one.tick(), content="1")
  let two = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(2))
  two.set_target(1.0)
  inspect(two.tick(), content="0.5")
  two.set_target(1.0)
  inspect(two.tick(), content="1")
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
  let production = @dsp.ParamRamp(
    Level(start.to_double()),
    duration=@dsp.RampTime::from_valid(seconds, rate48()),
  )
  let ramp = @float_voice.Ramp(
    start,
    length=@float_voice.Ticks::of_seconds(seconds, RATE),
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
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32)) => {
    try {
      let (a, b, c) = input
      ramp_gap(
        (a % 4800 + 1).reinterpret_as_int(),
        ramp_value(b),
        ramp_value(c),
      ) <=
      8.0
    } catch {
      _ => false
    }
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

///|
test "a span beyond binary32 reaches its target at once instead of NaN" {
  let ramp = @float_voice.Ramp(-3.0e38, length=@float_voice.Ticks::of_count(4))
  ramp.set_target(3.0e38)
  for _ in 0..<4 {
    assert_eq(ramp.tick(), 3.0e38)
  }
  assert_eq(ramp.current(), 3.0e38)
}

///|
test "a duration is a whole number of ticks, rounded up; a negative or endless one is refused when prepared" {
  assert_eq(@float_voice.Ticks::of_seconds(0.003, 48000.0).count(), 144)
  assert_eq(@float_voice.Ticks::of_seconds(0.0, 48000.0).count(), 0)
  assert_eq(@float_voice.Ticks::of_seconds(1.5, 1.0).count(), 2)
}

///|
test "a duration that is negative, not finite, beyond 2^31 - 1 ticks or at a rate that is not one is refused, saying which" {
  let seconds = (s : Double, rate : Double) => {
    refusal(() => ignore(@float_voice.Ticks::of_seconds(s, rate)))
  }
  assert_eq(seconds(-0.001, 48000.0), Some(Negative))
  assert_eq(
    refusal(() => ignore(@float_voice.Ticks::of_count(-1))),
    Some(Negative),
  )
  assert_eq(seconds(1.0e6, 48000.0), Some(TooLong))
  assert_eq(seconds(1.0, -48000.0), Some(NotARate))
  assert_eq(seconds(1.0, 0.0), Some(NotARate))
  assert_eq(seconds(1.0, @double.infinity), Some(NotARate))
  assert_eq(seconds(@double.not_a_number, 48000.0), Some(NotFinite))
  assert_eq(seconds(@double.infinity, 48000.0), Some(NotFinite))
  assert_eq(seconds(0.0, 48000.0), None)
}

///|
test "before its first tick a ramp reads its present value exactly, also near binary32's limit" {
  let ramp = @float_voice.Ramp(
    -1.7014117e38,
    length=@float_voice.Ticks::of_count(25),
  )
  ramp.set_target(1.7014117e38)
  // 25 · step rounds past the largest binary32 value.
  assert_eq(ramp.current(), -1.7014117e38)
  ramp.set_target(0.0)
  assert_eq(ramp.current(), -1.7014117e38)
  assert_true(ramp.tick().is_finite())
}

///|
test "a duration of no ticks is instant, any other is over at least one tick" {
  assert_true(@float_voice.Ticks::of_count(0) is Instant)
  assert_true(@float_voice.Ticks::of_seconds(0.0, 48000.0) is Instant)
  assert_true(@float_voice.Ticks::of_count(1) is Over(1))
  assert_true(@float_voice.Ticks::of_seconds(0.003, 48000.0) is Over(144))
}
