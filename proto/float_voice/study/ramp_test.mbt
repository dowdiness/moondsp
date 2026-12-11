// The Double countdown ramp against `dsp`'s, and `dsp`'s division in Float.

///|
#derive(Eq)
priv struct Level(Double)

///|
impl @dsp.Smoothable for Level with fn toward(current, target, keep) {
  Level(keep * current.0 + (1.0 - keep) * target.0)
}

///|
fn ramp_value(bits : UInt32) -> Double {
  ((bits % 2000001).reinterpret_as_int() - 1000000).to_double() / 1000.0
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
    let variant = @study.RampDouble(
      start,
      length=@math.ceil(seconds * RATE).to_int(),
    )
    production.set_target(Level(target))
    variant.set_target(target)
    // Both round relative to the values' magnitude, not to the span.
    let scale = (target - start).abs().max(start.abs()).max(target.abs())
    let mut ok = true
    for _ in 0..<(ticks + 2) {
      ok = ok && (production.tick().0 - variant.tick()).abs() <= 1.0e-9 * scale
    }
    ok
  })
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
test "measured: the per-tick Float division drifts from the line (in millionths), and stalls beyond 2^24 ticks" {
  let ticks = 1048576
  let dividing : DividingRamp = { current: 0.0, target: 1.0, left: ticks, }
  let mut worst = 0.0
  for k in 1..<=ticks {
    worst = worst.max(
      (dividing.tick().to_double() - k.to_double() / ticks.to_double()).abs(),
    )
  }
  inspect(
    one_decimal(worst * 1.0e6),
    content=(
      #|454.4
    ),
  )
  // (2^25 - 1) / 2^25 rounds to 1 in binary32: the first tick keeps 0.
  let long : DividingRamp = { current: 0.0, target: 1.0, left: 33554432, }
  inspect(long.tick(), content="0")
}
