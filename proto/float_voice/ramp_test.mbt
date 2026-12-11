// ParamRamp criteria for #458 stage B (fixed before comparing): a ramp of N
// ticks lands exactly on its target on tick N, never moves away from it,
// never leaves the interval between its start and target, and (migration.md)
// stays within 1e-6 of the ideal line for a normalized amplitude.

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
fn lands(values : Array[Double], start : Double, target : Double) -> Bool {
  let low = start.min(target)
  let high = start.max(target)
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
/// A value from -1000 to 1000 from `bits`.
fn ramp_value(bits : UInt32) -> Double {
  ((bits % 2000001).reinterpret_as_int() - 1000000).to_double() / 1000.0
}

///|
test "Double and Float ramps land on tick N, move monotonically and stay between start and target, also after retargeting" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, UInt32)) => {
    let (a, b, c, d) = input
    let ticks = ramp_ticks(a)
    let start = ramp_value(b)
    let first = ramp_value(c)
    let second = ramp_value(d)
    let wide = @float_voice.RampDouble(start, length=ticks)
    let narrow = @float_voice.RampFloat(Float::from_double(start), length=ticks)
    // Retarget partway through the first ramp.
    let partway = (d % ticks.reinterpret_as_uint()).reinterpret_as_int()
    wide.set_target(first)
    narrow.set_target(Float::from_double(first))
    let wide_first = Array::makei(partway, _ => wide.tick())
    let narrow_first = Array::makei(partway, _ => narrow.tick().to_double())
    let wide_from = wide.current()
    let narrow_from = narrow.current().to_double()
    wide.set_target(second)
    narrow.set_target(Float::from_double(second))
    let wide_second = Array::makei(ticks, _ => wide.tick())
    let narrow_second = Array::makei(ticks, _ => narrow.tick().to_double())
    let second_f = Float::from_double(second).to_double()
    (partway == 0 || first == start || lands_partway(wide_first, start, first)) &&
    (
      partway == 0 ||
      first == start ||
      lands_partway(
        narrow_first,
        Float::from_double(start).to_double(),
        Float::from_double(first).to_double(),
      )
    ) &&
    (second == first || lands(wide_second, wide_from, second)) &&
    (second == first || lands(narrow_second, narrow_from, second_f)) &&
    wide.tick() == second &&
    narrow.tick().to_double() == second_f
  })
}

///|
/// `lands` for a ramp cut short: monotone toward `target` and between.
fn lands_partway(
  values : Array[Double],
  start : Double,
  target : Double,
) -> Bool {
  lands([..values, target], start, target)
}

///|
test "zero, one and two tick ramps" {
  let zero = @float_voice.RampFloat(0.0, length=0)
  zero.set_target(1.0)
  inspect(zero.current(), content="1")
  let one = @float_voice.RampFloat(0.0, length=1)
  one.set_target(1.0)
  inspect(one.current(), content="0")
  inspect(one.tick(), content="1")
  inspect(one.tick(), content="1")
  let two = @float_voice.RampFloat(0.0, length=2)
  two.set_target(1.0)
  inspect(two.tick(), content="0.5")
  inspect(two.tick(), content="1")
  // Setting the target it already has does not restart it.
  two.set_target(1.0)
  inspect(two.tick(), content="1")
}

///|
test "a Double countdown ramp follows the production ramp within 1e-9 of the larger of its span and its values" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, c) = input
    let ticks = (a % 4800 + 1).reinterpret_as_int()
    let start = ramp_value(b)
    let target = ramp_value(c)
    let seconds = ticks.to_double() / RATE
    let production = @dsp.ParamRamp(
      Level(start),
      duration=@dsp.RampTime::from_valid(seconds, rate48()),
    )
    let length = @math.ceil(seconds * RATE).to_int()
    let prototype = @float_voice.RampDouble(start, length~)
    production.set_target(Level(target))
    prototype.set_target(target)
    // Both round relative to the values' magnitude, not to the span.
    let span = (target - start).abs().max(start.abs()).max(target.abs())
    let mut ok = true
    for _ in 0..<(length + 2) {
      ok = ok && (production.tick().0 - prototype.tick()).abs() <= 1.0e-9 * span
    }
    ok
  })
}

///|
/// The largest distance from the ideal line of a ramp from 0 to 1 over
/// `ticks`, each value from `tick`.
fn line_error(ticks : Int32, tick : () -> Double) -> Double {
  let mut worst = 0.0
  for k in 1..<=ticks {
    let ideal = k.to_double() / ticks.to_double()
    worst = worst.max((tick() - ideal).abs())
  }
  worst
}

///|
/// The production ramp in `Float`: the per-tick division alone narrowed.
priv struct DividingRamp {
  mut current : Float
  target : Float
  mut left : Int32
}

///|
fn DividingRamp::tick(self : DividingRamp) -> Float {
  guard self.left > 0 else { return self.current }
  let left = self.left - 1
  self.left = left
  self.current = if left == 0 {
    self.target
  } else {
    let keep = Float::from_int(left) / Float::from_int(left + 1)
    keep * self.current + ((1.0 : Float) - keep) * self.target
  }
  self.current
}

///|
test "a Float countdown ramp of 2^20 ticks stays within 1e-6 of the line" {
  let ticks = 1048576
  let countdown = @float_voice.RampFloat(0.0, length=ticks)
  countdown.set_target(1.0)
  assert_true(line_error(ticks, () => countdown.tick().to_double()) <= 1.0e-6)
  let wide = @float_voice.RampDouble(0.0, length=ticks)
  wide.set_target(1.0)
  assert_true(line_error(ticks, () => wide.tick()) <= 1.0e-12)
}

///|
test "measured: the per-tick Float division drifts from the line, and stalls beyond 2^24 ticks" {
  let ticks = 1048576
  let dividing : DividingRamp = { current: 0.0, target: 1.0, left: ticks, }
  inspect(
    line_error(ticks, () => dividing.tick().to_double()) > 1.0e-6,
    content="true",
  )
  let dividing : DividingRamp = { current: 0.0, target: 1.0, left: ticks, }
  let worst = line_error(ticks, () => dividing.tick().to_double())
  inspect(
    one_decimal(worst * 1.0e6),
    content=(
      #|454.4
    ),
  )
  // (2^25 - 1) / 2^25 rounds to 1 in binary32: the first ticks keep 0.
  let long : DividingRamp = { current: 0.0, target: 1.0, left: 33554432, }
  inspect(long.tick(), content="0")
}
