///|
#derive(Eq)
priv struct Level(Double)

///|
let level_moves : Ref[Int32] = { val: 0, }

///|
/// A weighted mean that misses `target` at keep 0 for some values.
impl @dsp.Smoothable for Level with fn toward(current, target, keep) {
  level_moves.val += 1
  Level(current.0 + (target.0 - current.0) * (1.0 - keep))
}

///|
/// A level from -1000 to 1000 in tenths.
fn level(bits : UInt64) -> Level {
  Level(((bits % 20001UL).to_double() - 10000.0) / 10.0)
}

///|
let ramp_rates : Array[Double] = [1.0, 44100.0, 48000.0, 96000.0]

///|
/// A length of 0 to 4 whole samples, up to 4 samples, or up to 2000 samples,
/// at one of `ramp_rates`, and the ticks a ramp of it takes.
fn ramp_length(bits : UInt64) -> (@dsp.RampTime, Int32) raise {
  let rate = @dsp.SampleRate(ramp_rates[(bits % 4UL).to_int()])
  let samples = match bits / 4UL % 3UL {
    0UL => (bits / 16UL % 5UL).to_double()
    1UL => (bits / 16UL % 4001UL).to_double() / 1000.0
    _ => (bits / 16UL % 2000001UL).to_double() / 1000.0
  }
  let seconds = samples / rate.hz()
  (@dsp.RampTime(seconds, rate), @math.ceil(seconds * rate.hz()).to_int())
}

///|
fn below(bits : UInt64, ticks : Int32) -> Int32 {
  if ticks == 0 {
    0
  } else {
    (bits % ticks.to_uint64()).to_int()
  }
}

///|
/// Whether `ticks` more ticks of `ramp` keep `value` without moving it.
fn rests(ramp : @dsp.ParamRamp[Level], value : Level, ticks : Int32) -> Bool {
  let moves = level_moves.val
  for _ in 0..<ticks {
    guard ramp.tick() == value && ramp.current() == value else { return false }
  }
  level_moves.val == moves
}

///|
/// Sets `to` after `ahead` ticks of a ramp toward `first`, then checks that
/// the ramp reaches `to` after exactly `ticks` ticks and stays there.
fn[T : @dsp.Smoothable + Eq] lands_after(
  ramp : @dsp.ParamRamp[T],
  first : T,
  to : T,
  ahead : Int32,
  ticks : Int32,
) -> Bool {
  guard first != to else { return true }
  ramp.set_target(first)
  for _ in 0..<ahead {
    ignore(ramp.tick())
  }
  let start = ramp.current()
  ramp.set_target(to)
  guard ramp.target() == to else { return false }
  for _ in 0..<ticks {
    guard start == to || ramp.current() != to else { return false }
    guard ramp.tick() == ramp.current() else { return false }
  }
  for _ in 0..<=ticks {
    guard ramp.current() == to && ramp.tick() == to else { return false }
  }
  true
}

///|
test "prop: a PhaseStep ramp lands on its target after exactly its length and stays" {
  let rate = @dsp.SampleRate(RATE_HZ)
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, first_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    lands_after(
      @dsp.ParamRamp(audible_step(from_bits, rate), duration=length),
      audible_step(first_bits, rate),
      audible_step(to_bits, rate),
      below(first_bits, ticks),
      ticks,
    )
  })
}

///|
test "prop: a ramp of your own type lands on its target after exactly its length and rests" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, first_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.ParamRamp(level(from_bits), duration=length)
    lands_after(
      ramp,
      level(first_bits),
      level(to_bits),
      below(first_bits, ticks),
      ticks,
    ) &&
    rests(ramp, ramp.target(), ticks + 1)
  })
}

///|
test "prop: a PhaseStep ramp moves monotonically along its line" {
  let rate = @dsp.SampleRate(RATE_HZ)
  let unit = 0x1.0p-32
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let from = audible_step(from_bits, rate).turns()
    let to = audible_step(to_bits, rate).turns()
    let ramp = @dsp.ParamRamp(audible_step(from_bits, rate), duration=length)
    ramp.set_target(audible_step(to_bits, rate))
    let mut previous = from
    // Each tick takes the mean toward the line's next point from where the
    // last tick left off, `left / (left + 1)` of the way kept, and rounds it
    // up to one unit toward the target: a lead `e` becomes at most
    // `e · left / (left + 1) + 1` units.
    let mut lead = 0.0
    for j in 1..<=ticks {
      let value = ramp.tick().turns()
      let left = (ticks - j).to_double()
      lead = lead * left / (left + 1.0) + 1.0
      let line = from + (to - from) * j.to_double() / ticks.to_double()
      let toward = if from <= to {
        previous <= value && value <= to
      } else {
        to <= value && value <= previous
      }
      guard toward && (value - line).abs() <= lead * unit else { return false }
      previous = value
    }
    true
  })
}

///|
test "prop: setting the same target again changes nothing" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ahead = below(to_bits, 2 * ticks + 1)
    let play = (again : Bool) => {
      let ramp = @dsp.ParamRamp(level(from_bits), duration=length)
      ramp.set_target(level(to_bits))
      for _ in 0..<ahead {
        ignore(ramp.tick())
      }
      if again {
        ramp.set_target(level(to_bits))
      }
      let moves = level_moves.val
      let values = [ramp.current()]
      for _ in 0..<=ticks {
        values.push(ramp.tick())
      }
      (values, level_moves.val - moves)
    }
    play(true) == play(false)
  })
}

///|
test "prop: reset jumps to a value at once and rests there without moving" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits, value_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.ParamRamp(level(from_bits), duration=length)
    ramp.set_target(level(to_bits))
    for _ in 0..<below(value_bits, ticks) {
      ignore(ramp.tick())
    }
    let value = level(value_bits)
    ramp.reset(value)
    ramp.current() == value &&
    ramp.target() == value &&
    rests(ramp, value, ticks + 1)
  })
}

///|
test "prop: a ramp time is accepted exactly when at least 0 and at most 2147483647 samples, rounded up" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let accepted = seconds >= 0.0 &&
        @math.ceil(seconds * rate.hz()) <= 2147483647.0
      match (Ok(@dsp.RampTime(seconds, rate)) catch { e => Err(e) }) {
        Ok(_) => accepted
        Err(@dsp.InvalidRampTime(rejected)) =>
          !accepted && rejected.to_string() == seconds.to_string()
        Err(_) => false
      }
    },
    max_success=1000,
  )
}

///|
test "prop: RampTime::from_valid builds what RampTime builds" {
  @qc.quick_check_fn_error((bits : UInt64) => {
    let rate = @dsp.SampleRate(ramp_rates[(bits % 4UL).to_int()])
    let seconds = (bits / 4UL % 4001UL).to_double() / 1000.0 / rate.hz()
    let built = @dsp.ParamRamp(
      Level(0.0),
      duration=@dsp.RampTime(seconds, rate),
    )
    let aborting = @dsp.ParamRamp(
      Level(0.0),
      duration=@dsp.RampTime::from_valid(seconds, rate),
    )
    built.set_target(Level(1000.0))
    aborting.set_target(Level(1000.0))
    for _ in 0..<8 {
      guard built.tick() == aborting.tick() else { return false }
    }
    true
  })
}

///|
test "a ramp time of 0 or -0 jumps, and 2147483647 samples is the longest" {
  let rate = @dsp.SampleRate(1.0)
  for zero in [0.0, -0.0] {
    let ramp = @dsp.ParamRamp(Level(0.0), duration=@dsp.RampTime(zero, rate))
    ramp.set_target(Level(5.0))
    assert_true(ramp.current() == Level(5.0))
  }
  ignore(@dsp.RampTime(2147483647.0, rate))
  let past = Ok(@dsp.RampTime(2147483648.0, rate)) catch { e => Err(e) }
  assert_true(past is Err(@dsp.InvalidRampTime(_)))
}

///|
test "panic RampTime::from_valid aborts on a negative time" {
  ignore(@dsp.RampTime::from_valid(-1.0e-300, @dsp.SampleRate(RATE_HZ)))
}

///|
test "panic RampTime::from_valid aborts on a time past 2147483647 samples" {
  ignore(
    @dsp.RampTime::from_valid(2147483648.0 / RATE_HZ, @dsp.SampleRate(RATE_HZ)),
  )
}
