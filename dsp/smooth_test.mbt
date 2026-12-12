///|
const RATE_HZ : Double = 48000.0

///|
/// The step of `freq_hz` at 48 kHz; 48000 Hz is one turn per sample.
fn step(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep(freq_hz, @dsp.SampleRate(RATE_HZ))
}

///|
fn smoother(seconds : Double) -> @dsp.ParamSmoother[@dsp.PhaseStep] raise {
  @dsp.ParamSmoother(
    step(0.0),
    smoothing=@dsp.SmoothingTime(seconds, @dsp.SampleRate(RATE_HZ)),
  )
}

///|
/// A whole frequency from -24000 to 24000 Hz, so its step at 48 kHz is 0 or
/// at least 1/48000 turns from 0.
fn audible_step(bits : UInt64, rate : @dsp.SampleRate) -> @dsp.PhaseStep {
  @dsp.PhaseStep::from_valid((bits % 48001UL).to_double() - 24000.0, rate)
}

///|
/// The turns a smoother with `smoothing` moves on its first tick from 0
/// toward a quarter turn.
fn first_tick(smoothing : @dsp.SmoothingTime, rate : @dsp.SampleRate) -> Double {
  let smoother = @dsp.ParamSmoother(
    @dsp.PhaseStep::from_valid(0.0, rate),
    smoothing~,
  )
  smoother.set_target(@dsp.PhaseStep::from_valid(rate.hz() / 4.0, rate))
  smoother.tick().turns()
}

///|
test "prop: a smoothing time is accepted exactly when finite, at least 0, and exp(-1 / (seconds * rate)) is below 1" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let accepted = seconds >= 0.0 &&
        seconds < 1.0 / 0.0 &&
        (seconds == 0.0 || @math.exp(-1.0 / (seconds * rate.hz())) < 1.0)
      match (Ok(@dsp.SmoothingTime(seconds, rate)) catch { e => Err(e) }) {
        Ok(_) => accepted
        Err(@dsp.InvalidSmoothingTime(rejected)) =>
          !accepted && rejected.to_string() == seconds.to_string()
        Err(_) => false
      }
    },
    max_success=1000,
  )
}

///|
test "prop: from rest, the first tick moves 1 - exp(-1 / (seconds * rate)) of the way" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let time = @dsp.SmoothingTime(seconds, rate) catch { _ => return true }
      let moved = if seconds == 0.0 {
        0.25
      } else {
        (1.0 - @math.exp(-1.0 / (seconds * rate.hz()))) * 0.25
      }
      // A step moves in whole units (2⁻³² turn), rounded toward its target.
      first_tick(time, rate) == @math.ceil(moved * 0x1.0p32) * 0x1.0p-32
    },
    max_success=1000,
  )
}

///|
test "prop: SmoothingTime::from_valid builds what SmoothingTime builds" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let time = @dsp.SmoothingTime(seconds, rate) catch { _ => return true }
      first_tick(@dsp.SmoothingTime::from_valid(seconds, rate), rate) ==
      first_tick(time, rate)
    },
    max_success=1000,
  )
}

///|
test "panic SmoothingTime::from_valid aborts on a negative time" {
  ignore(@dsp.SmoothingTime::from_valid(-1.0, @dsp.SampleRate(RATE_HZ)))
}

///|
test "panic SmoothingTime::from_valid aborts on a non-finite time" {
  ignore(@dsp.SmoothingTime::from_valid(0.0 / 0.0, @dsp.SampleRate(RATE_HZ)))
}

///|
test "panic SmoothingTime::from_valid aborts on a time whose factor rounds to 1" {
  ignore(@dsp.SmoothingTime::from_valid(1.0e300, @dsp.SampleRate(RATE_HZ)))
}

///|
test "prop: a smoothing time of 0 or -0 reaches any target on the first tick" {
  let rate = @dsp.SampleRate(RATE_HZ)
  @qc.quick_check_fn((input : (UInt64, UInt64)) => {
    let zero = if input.0 % 2UL == 0UL { 0.0 } else { -0.0 }
    let to = audible_step(input.1, rate)
    let smoother = @dsp.ParamSmoother(
      audible_step(input.0 >> 1, rate),
      smoothing=@dsp.SmoothingTime::from_valid(zero, rate),
    )
    smoother.set_target(to)
    smoother.tick() == to
  })
}

///|
test "prop: a glide moves monotonically toward its target and ends on it" {
  let rate = @dsp.SampleRate(RATE_HZ)
  @qc.quick_check_fn((input : (UInt64, UInt64, UInt64)) => {
    let (time_bits, from_bits, to_bits) = input
    // 0.001 to 2 ms, so every glide ends within the ticks below.
    let seconds = ((time_bits % 2000UL).to_double() + 1.0) / 1000000.0
    let from = audible_step(from_bits, rate)
    let to = audible_step(to_bits, rate)
    let smoother = @dsp.ParamSmoother(
      from,
      smoothing=@dsp.SmoothingTime::from_valid(seconds, rate),
    )
    smoother.set_target(to)
    let mut previous = from
    for _ in 0..<100000 {
      let next = smoother.tick()
      let toward = if from <= to {
        previous <= next && next <= to
      } else {
        to <= next && next <= previous
      }
      guard toward else { return false }
      previous = next
    }
    previous == to
  })
}

///|
test "shorter smoothing times move faster than longer ones" {
  let fast = smoother(0.001)
  let slow = smoother(0.02)
  fast.set_target(step(12000.0))
  slow.set_target(step(12000.0))
  for _ in 0..<64 {
    ignore(fast.tick())
    ignore(slow.tick())
  }
  assert_true(fast.current().turns() > slow.current().turns())
  assert_true(slow.current().turns() > 0.0)
}

///|
test "reset jumps to a value and rests there" {
  let smoother = smoother(0.01)
  smoother.set_target(step(12000.0))
  ignore(smoother.tick())
  smoother.reset(step(440.0))
  assert_eq(smoother.current(), step(440.0))
  assert_eq(smoother.target(), step(440.0))
  assert_eq(smoother.tick(), step(440.0))
}

///|
test "a glide ends exactly on its target" {
  let smoother = smoother(0.02)
  // 110 Hz to 880 Hz at 48 kHz: without settling, rounding stalls the glide
  // short of the target forever.
  smoother.reset(step(110.0))
  smoother.set_target(step(880.0))
  for _ in 0..<48000 {
    ignore(smoother.tick())
  }
  assert_eq(smoother.current(), step(880.0))
}

///|
test "a glide toward a step past the Nyquist frequency goes down through 0 Hz" {
  // 30 kHz at 48 kHz is heard as -18 kHz, so the glide from 18 kHz takes
  // the folded way: down through 0, not up across the Nyquist frequency.
  let smoother = smoother(0.001)
  smoother.reset(step(18000.0))
  smoother.set_target(step(30000.0))
  let mut previous = smoother.current().turns()
  let mut crossed_zero = false
  for _ in 0..<4800 {
    let next = smoother.tick().turns()
    assert_true(next <= previous)
    crossed_zero = crossed_zero || next < 0.0
    previous = next
  }
  assert_true(crossed_zero)
  assert_eq(smoother.current(), step(-18000.0))
}

///|
test "Smoothable::toward for PhaseStep preserves endpoints and stays within [-0.5, 0.5)" {
  let rate = @dsp.SampleRate::SampleRate(1.0)
  let max_below_half = @dsp.PhaseStep::PhaseStep(0.49999999999999994, rate)
  let neg_half = @dsp.PhaseStep::PhaseStep(-0.5, rate)
  assert_eq(
    @dsp.Smoothable::toward(max_below_half, neg_half, 1.0),
    max_below_half,
  )
  assert_eq(@dsp.Smoothable::toward(max_below_half, neg_half, 0.0), neg_half)
  assert_eq(@dsp.Smoothable::toward(neg_half, max_below_half, 1.0), neg_half)
  assert_eq(
    @dsp.Smoothable::toward(neg_half, max_below_half, 0.0),
    max_below_half,
  )
  for keep in [0.0, 0.25, 0.5, 0.75, 0.9999999999999999, 1.0] {
    let a = @dsp.Smoothable::toward(max_below_half, neg_half, keep)
    assert_true(a.turns() >= -0.5 && a.turns() < 0.5)
    assert_true(
      a.turns() >= neg_half.turns() && a.turns() <= max_below_half.turns(),
    )
    let b = @dsp.Smoothable::toward(neg_half, max_below_half, keep)
    assert_true(b.turns() >= -0.5 && b.turns() < 0.5)
    assert_true(
      b.turns() >= neg_half.turns() && b.turns() <= max_below_half.turns(),
    )
  }
}

///|
test "Smoothable::toward for PhaseStep handles non-finite and out-of-range keep safely" {
  let rate = @dsp.SampleRate::SampleRate(1.0)
  let pairs : Array[(@dsp.PhaseStep, @dsp.PhaseStep)] = [
    (
      @dsp.PhaseStep::PhaseStep(-0.5, rate),
      @dsp.PhaseStep::PhaseStep(0.49999999999999994, rate),
    ),
    (
      @dsp.PhaseStep::PhaseStep(0.49999999999999994, rate),
      @dsp.PhaseStep::PhaseStep(-0.5, rate),
    ),
    (
      @dsp.PhaseStep::PhaseStep(0.0, rate),
      @dsp.PhaseStep::PhaseStep(0.25, rate),
    ),
    (
      @dsp.PhaseStep::PhaseStep(0.25, rate),
      @dsp.PhaseStep::PhaseStep(0.0, rate),
    ),
  ]
  let keeps : Array[Double] = [
    @double.not_a_number, @double.infinity, @double.neg_infinity, -1.0, -1.0e300,
    1.5, 1.0e300,
  ]
  for pair in pairs {
    let (current, target) = pair
    let lo = if current.turns() < target.turns() {
      current.turns()
    } else {
      target.turns()
    }
    let hi = if current.turns() > target.turns() {
      current.turns()
    } else {
      target.turns()
    }
    for keep in keeps {
      let result = @dsp.Smoothable::toward(current, target, keep)
      let t = result.turns()
      assert_true(@dsp.is_finite(t))
      assert_true(t >= -0.5 && t < 0.5)
      assert_true(t >= lo && t <= hi)
    }
  }
}
