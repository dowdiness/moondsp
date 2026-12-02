///|
/// The step of `freq_hz` at 48 kHz; 48000 Hz is one turn per sample.
fn step(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep(freq_hz, @dsp.SampleRate(48000.0))
}

///|
fn smoother(smoothing_ms : Double) -> @dsp.ParamSmoother[@dsp.PhaseStep] raise {
  @dsp.ParamSmoother(
    step(0.0),
    smoothing_ms~,
    sample_rate=@dsp.SampleRate(48000.0),
  )
}

///|
test "param smoother approaches the target monotonically" {
  let smoother = smoother(10.0)
  smoother.set_target(step(12000.0))
  let mut previous = smoother.tick().turns()
  assert_true(previous > 0.0)
  assert_true(previous < 0.25)
  for _ in 0..<255 {
    let next = smoother.tick().turns()
    assert_true(next >= previous)
    assert_true(next <= 0.25)
    previous = next
  }
  for _ in 0..<8192 {
    previous = smoother.tick().turns()
  }
  assert_true(0.25 - previous < 0.000001)
}

///|
test "shorter smoothing times move faster than longer ones" {
  let fast = smoother(1.0)
  let slow = smoother(20.0)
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
test "a smoothing time of 0 jumps at once" {
  let smoother = smoother(0.0)
  smoother.set_target(step(440.0))
  assert_eq(smoother.tick(), step(440.0))
}

///|
test "a negative or non-finite smoothing time is rejected" {
  for smoothing_ms in [-1.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_true(
      (Ok(smoother(smoothing_ms)) catch { e => Err(e) })
      is Err(@dsp.InvalidSmoothingTime(_)),
    )
  }
}

///|
test "reset jumps to a value and rests there" {
  let smoother = smoother(10.0)
  smoother.set_target(step(12000.0))
  ignore(smoother.tick())
  smoother.reset(step(440.0))
  assert_eq(smoother.current(), step(440.0))
  assert_eq(smoother.target(), step(440.0))
  assert_eq(smoother.tick(), step(440.0))
}

///|
test "a glide ends exactly on its target" {
  let smoother = smoother(20.0)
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
  let smoother = smoother(1.0)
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
