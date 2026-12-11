// PhaseStep smoothing criteria for #458 stage B (fixed before comparing):
// checking the weight once gives the production values exactly; the Q0.32
// smoother ends every glide exactly on its target, moves monotonically, and
// stays within 0.1 cent of the Double glide while a 20 ms glide runs, or
// within 0.02 Hz near 0 Hz, where cents mean nothing. (Truncating each move
// errs by at most about 1.5 units a tick; the one-pole filter bounds the sum
// by 1.5 / (1 − keep) units, 0.016 Hz at 20 ms and 48 kHz.)

///|
/// A step from `bits`: -24 kHz to 24 kHz in 0.01 Hz, at 48 kHz.
fn step_hz(bits : UInt32) -> Double {
  ((bits % 4800001).reinterpret_as_int() - 2400000).to_double() / 100.0
}

///|
test "a weight checked once leaves every smoothed PhaseStep the production value" {
  @qc.quick_check_fn((input : (UInt32, Array[(UInt32, UInt32)])) => {
    let (seconds_bits, moves) = input
    let seconds = (seconds_bits % 2001).reinterpret_as_int().to_double() / 1.0e4
    let start = @dsp.PhaseStep::from_valid(step_hz(seconds_bits), rate48())
    let production = @dsp.ParamSmoother(
      start,
      smoothing=@dsp.SmoothingTime::from_valid(seconds, rate48()),
    )
    let prototype = @float_voice.StepSmootherDouble(
      start.turns(),
      keep=@float_voice.Keep::of_seconds(seconds, RATE).unwrap(),
    )
    let mut same = true
    for retarget in moves {
      let target = @dsp.PhaseStep::from_valid(step_hz(retarget.0), rate48())
      production.set_target(target)
      prototype.set_target(target.turns())
      for _ in 0..<(retarget.1 % 2000).reinterpret_as_int() {
        same = same &&
          production.tick().turns().reinterpret_as_uint64() ==
          prototype.tick().reinterpret_as_uint64()
      }
    }
    same
  })
}

///|
test "a smoothing weight is checked once: negative, NaN, infinite or stationary times are refused" {
  assert_true(@float_voice.Keep::of_seconds(-0.01, RATE) is None)
  assert_true(@float_voice.Keep::of_seconds(@double.not_a_number, RATE) is None)
  assert_true(@float_voice.Keep::of_seconds(@double.infinity, RATE) is None)
  assert_true(@float_voice.Keep::of_seconds(1.0e300, RATE) is None)
  assert_eq(
    @float_voice.Keep::of_seconds(0.0, RATE).map(k => k.value()),
    Some(0.0),
  )
  assert_true(@float_voice.Keep::of_seconds(0.02, RATE) is Some(_))
}

///|
/// A 20 ms glide from `from` Hz to `to` Hz at 48 kHz in Q0.32 beside the
/// Double one: whether it ends exactly on the target, moves monotonically,
/// and stays within 0.1 cent or 0.02 Hz of the Double glide.
fn q32_glide(from : Double, to : Double) -> Bool {
  let keep = @float_voice.Keep::of_seconds(0.02, RATE).unwrap()
  let wide = @float_voice.StepSmootherDouble(from / RATE, keep~)
  let fixed = @float_voice.StepSmootherQ32(
    @float_voice.StepQ32::from_turns(from / RATE),
    keep~,
  )
  let target = @float_voice.StepQ32::from_turns(to / RATE)
  wide.set_target(to / RATE)
  fixed.set_target(target)
  let rising = target > fixed.current()
  let mut previous = fixed.current()
  let mut ok = true
  for _ in 0..<48000 {
    let exact = wide.tick()
    let step = fixed.tick()
    ok = ok &&
      (if rising { step >= previous } else { step <= previous }) &&
      (
        step == target ||
        (step.turns() - exact).abs() <= exact.abs() * 5.8e-5 ||
        (step.turns() - exact).abs() * RATE <= 0.02
      )
    previous = step
  }
  ok && fixed.current() == target
}

///|
test "a Q0.32 glide ends on its target, moves monotonically, and stays within 0.1 cent of the Double glide" {
  @qc.quick_check_fn((input : (UInt32, UInt32)) => {
    q32_glide(step_hz(input.0), step_hz(input.1))
  })
  assert_true(q32_glide(220.0, 440.0))
  assert_true(q32_glide(20.0, 18000.0))
  assert_true(q32_glide(-23999.0, 23999.0))
}

///|
test "a Q0.32 smoother with a time near zero lands on its target on the first tick, never past it" {
  let keep = @float_voice.Keep::of_seconds(1.0e-9, RATE).unwrap()
  for
    pair in [
      (0, 2147483647),
      (2147483647, -2147483648),
      (-2147483648, 2147483647),
      (100, 16777217),
      (-16777217, 3),
    ] {
    let fixed = @float_voice.StepSmootherQ32(
      @float_voice.StepQ32::of_units(pair.0),
      keep~,
    )
    let target = @float_voice.StepQ32::of_units(pair.1)
    fixed.set_target(target)
    assert_eq(fixed.tick(), target)
  }
}

///|
/// The jump in Hz with which a Q0.32 glide of `seconds` from 220 to 440 Hz
/// ends.
fn final_jump_hz(seconds : Double) -> Double {
  let fixed = @float_voice.StepSmootherQ32(
    @float_voice.StepQ32::from_turns(220.0 / RATE),
    keep=@float_voice.Keep::of_seconds(seconds, RATE).unwrap(),
  )
  let target = @float_voice.StepQ32::from_turns(440.0 / RATE)
  fixed.set_target(target)
  let mut previous = fixed.current()
  while fixed.current() != target {
    previous = fixed.current()
    ignore(fixed.tick())
  }
  (target.turns() - previous.turns()) * RATE
}

///|
test "measured: the last jump of a Q0.32 glide grows with its time constant" {
  inspect(final_jump_hz(0.02) <= 0.012, content="true")
  inspect(
    one_decimal(final_jump_hz(10.0)),
    content=(
      #|5.4
    ),
  )
}
