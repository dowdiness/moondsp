///|
#derive(Eq)
priv struct Level(Double)

///|
let level_moves : Ref[Int32] = { val: 0, }

///|
impl @dsp.Smoothable for Level with fn toward(current, target, keep) {
  level_moves.val += 1
  Level(keep * current.0 + (1.0 - keep) * target.0)
}

///|
/// Whether `ticks` more ticks of `ramp` keep `value` without moving it.
fn rests(ramp : @dsp.ParamRamp[Level], value : Level, ticks : Int32) -> Bool {
  let moves = level_moves.val
  for _ in 0..<ticks {
    guard ramp.tick() == value else { return false }
  }
  level_moves.val == moves
}

///|
let ramp_rates : Array[Double] = [1.0, 44100.0, 48000.0, 96000.0]

///|
/// A length of up to 4 or up to 2000 samples, often fractional, at one of
/// `ramp_rates`, and the ticks a ramp of it takes.
fn ramp_length(bits : UInt64) -> (@dsp.StageLength, Int32) raise {
  let rate = @dsp.SampleRate(ramp_rates[(bits % 4UL).to_int()])
  let range = if bits / 4UL % 2UL == 0UL { 4001UL } else { 2000001UL }
  let seconds = (bits / 8UL % range).to_double() / 1000.0 / rate.hz()
  let samples = seconds * rate.hz()
  let ticks = @math.ceil(samples).to_int()
  (@dsp.StageLength(seconds, rate), if ticks < 1 { 1 } else { ticks })
}

///|
/// A whole level from -1000 to 1000.
fn level(bits : UInt64) -> Level {
  Level((bits % 2001UL).to_double() - 1000.0)
}

///|
/// Sets `to` after `ahead` ticks of a ramp toward `first`, then checks that
/// the ramp reaches `to` on exactly its `ticks`-th tick and stays there.
fn[T : @dsp.Smoothable + Eq] lands_after(
  ramp : @dsp.ParamRamp[T],
  first : T,
  to : T,
  ahead : Int32,
  ticks : Int32,
) -> Bool {
  ramp.set_target(first)
  for _ in 0..<ahead {
    ignore(ramp.tick())
  }
  let start = ramp.current()
  ramp.set_target(to)
  guard ramp.target() == to else { return false }
  for _ in 1..<ticks {
    let value = ramp.tick()
    guard start == to || value != to else { return false }
    guard ramp.current() == value else { return false }
  }
  for _ in 0..<=ticks {
    guard ramp.tick() == to && ramp.current() == to else { return false }
  }
  true
}

///|
test "prop: a PhaseStep ramp lands on its target after exactly its length and stays" {
  let rate = @dsp.SampleRate(RATE_HZ)
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, first_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.ParamRamp(audible_step(from_bits, rate), length~)
    lands_after(
      ramp,
      audible_step(first_bits, rate),
      audible_step(to_bits, rate),
      (first_bits % ticks.to_uint64()).to_int(),
      ticks,
    )
  })
}

///|
test "prop: a ramp of your own type lands on its target after exactly its length and rests" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, first_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.ParamRamp(level(from_bits), length~)
    lands_after(
      ramp,
      level(first_bits),
      level(to_bits),
      (first_bits % ticks.to_uint64()).to_int(),
      ticks,
    ) &&
    rests(ramp, level(to_bits), ticks)
  })
}

///|
test "prop: a ramp moves monotonically in equal steps" {
  let rate = @dsp.SampleRate(RATE_HZ)
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let from = audible_step(from_bits, rate).turns()
    let to = audible_step(to_bits, rate).turns()
    let ramp = @dsp.ParamRamp(audible_step(from_bits, rate), length~)
    ramp.set_target(audible_step(to_bits, rate))
    let mut previous = from
    for j in 1..<=ticks {
      let value = ramp.tick().turns()
      let line = from + (to - from) * j.to_double() / ticks.to_double()
      let toward = if from <= to {
        previous <= value && value <= to
      } else {
        to <= value && value <= previous
      }
      guard toward && (value - line).abs() <= 1.0e-15 * j.to_double() else {
        return false
      }
      previous = value
    }
    true
  })
}

///|
test "prop: reset jumps to a value at once and rests there without moving" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits, value_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.ParamRamp(level(from_bits), length~)
    ramp.set_target(level(to_bits))
    for _ in 0..<(value_bits % ticks.to_uint64()).to_int() {
      ignore(ramp.tick())
    }
    let value = level(value_bits)
    ramp.reset(value)
    ramp.current() == value &&
    ramp.target() == value &&
    rests(ramp, value, ticks + 1)
  })
}
