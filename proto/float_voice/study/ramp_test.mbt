// The Double countdown ramp against `dsp`'s, and `dsp`'s division in Float.

///|
#derive(Eq)
priv struct Level(Double)

///|
impl @study.PinnedSmoothable for Level with fn toward(current, target, keep) {
  Level(keep * current.0 + (1.0 - keep) * target.0)
}

///|
fn ramp_value(bits : UInt32) -> Double {
  ((bits % 2000001).reinterpret_as_int() - 1000000).to_double() / 1000.0
}

///|
test "a Double countdown ramp follows the production ramp through retargets and resets, within 1e-9 relative to its spans and values" {
  @qc.quick_check_fn((input : (UInt32, UInt32, Array[(UInt32, UInt32, UInt32)])) => {
    let (a, b, events) = input
    // Lengths from 0 ticks, which jumps, to 100 ms.
    let ticks = (a % 4801).reinterpret_as_int()
    let start = ramp_value(b)
    let seconds = ticks.to_double() / RATE
    let production = @study.ParamRampPreC3(
      Level(start),
      length=@math.ceil(seconds * RATE).to_int(),
    )
    let variant = @study.RampDouble(
      start,
      length=@math.ceil(seconds * RATE).to_int(),
    )
    // Both round relative to the values' magnitude, not to the span.
    let mut scale = start.abs()
    let mut target = start
    let mut ok = true
    for event in events {
      let (kind, bits, count) = event
      let value = ramp_value(bits)
      scale = scale.max(value.abs()).max((value - target).abs())
      target = value
      if kind % 5 == 0 {
        production.reset(Level(value))
        variant.reset(value)
      } else {
        production.set_target(Level(value))
        variant.set_target(value)
      }
      // As often mid-ramp as after it.
      let limit = 2 * ticks + 2
      for _ in 0..<(count % limit.reinterpret_as_uint()).reinterpret_as_int() {
        ok = ok &&
          (production.tick().0 - variant.tick()).abs() <= 1.0e-9 * scale
      }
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
  // 2^25 - 1 has no binary32 value and rounds to 2^25, so keep is 1 and the
  // first tick keeps 0. Above 2^24 every tick whose left + 1 rounds down to
  // left stalls.
  let long : DividingRamp = { current: 0.0, target: 1.0, left: 33554432, }
  inspect(long.tick(), content="0")
}
