// Glide criteria: a Q0.32 glide ends exactly on its target, moves
// monotonically between its ends, and stays within 0.1 cent of the
// production Double glide, or within 0.02 Hz near 0 Hz, where cents mean
// nothing; for the times tested, 20 ms to 10 s, its last jump is at most one
// unit (much shorter times land in fewer, larger moves, at 0 s in one); a
// slow glide neither stalls nor jumps, and keeps its time constant within 1 %.

///|
/// A step from `bits`: -24 kHz to 24 kHz in 0.01 Hz, at 48 kHz.
fn step_hz(bits : UInt32) -> Double {
  ((bits % 4800001).reinterpret_as_int() - 2400000).to_double() / 100.0
}

///|
test "a smoothing time is checked once: negative, NaN, infinite, too slow to move a binary32 carry, or at a rate that is not positive, it is refused" {
  assert_true(@float_voice.Smoothing::of_seconds(-0.01, RATE) is None)
  assert_true(
    @float_voice.Smoothing::of_seconds(@double.not_a_number, RATE) is None,
  )
  assert_true(
    @float_voice.Smoothing::of_seconds(@double.infinity, RATE) is None,
  )
  assert_true(@float_voice.Smoothing::of_seconds(1.0e300, RATE) is None)
  assert_true(@float_voice.Smoothing::of_seconds(1.0e41, RATE) is None)
  // Below a share of 2⁻²⁴ (349.5 s at 48 kHz) a carry in [1/2, 1) no longer
  // moves by a whole binary32 step a tick; it stalls from 2⁻²⁵ (about 699 s).
  assert_true(@float_voice.Smoothing::of_seconds(349.0, RATE) is Some(_))
  assert_true(@float_voice.Smoothing::of_seconds(350.0, RATE) is None)
  assert_true(@float_voice.Smoothing::of_seconds(0.01, 0.0) is None)
  assert_true(@float_voice.Smoothing::of_seconds(0.01, -48000.0) is None)
  assert_true(@float_voice.Smoothing::of_seconds(0.0, @double.infinity) is None)
  assert_eq(
    @float_voice.Smoothing::of_seconds(0.0, RATE).map(s => s.share()),
    Some(1.0),
  )
}

///|
/// A glide of `seconds` from `from` Hz to `to` Hz at 48 kHz beside
/// `ParamSmoother[PhaseStep]`: whether it ends on its target, moves
/// monotonically, and stays within 0.1 cent or 0.02 Hz of the Double glide.
fn glide_matches(from : Double, to : Double, seconds : Double) -> Bool {
  let production = @dsp.ParamSmoother(
    @dsp.PhaseStep::from_valid(from, rate48()),
    smoothing=@dsp.SmoothingTime::from_valid(seconds, rate48()),
  )
  let glide = @float_voice.StepSmoother(
    @float_voice.StepQ32::from_turns(from / RATE),
    smoothing=@float_voice.Smoothing::of_seconds(seconds, RATE).unwrap(),
  )
  let target = @float_voice.StepQ32::from_turns(to / RATE)
  production.set_target(@dsp.PhaseStep::from_valid(to, rate48()))
  glide.set_target(target)
  let rising = target > glide.current()
  let mut previous = glide.current()
  let mut ok = true
  // 40 time constants: about 22 to cover 2³² units, then the last units
  // one by one at `rest · distance` a tick.
  for _ in 0..<(40.0 * seconds * RATE).to_int() {
    let exact = production.tick().turns()
    let step = glide.tick()
    let gap = (step.turns() - exact).abs()
    ok = ok &&
      (if rising { step >= previous } else { step <= previous }) &&
      (gap <= exact.abs() * 5.777e-5 || gap * RATE <= 0.02)
    previous = step
  }
  ok && glide.current() == target
}

///|
test "a Q0.32 glide ends on its target, moves monotonically, and stays within 0.1 cent of the Double glide" {
  @qc.quick_check_fn((input : (UInt32, UInt32)) => {
    glide_matches(step_hz(input.0), step_hz(input.1), 0.02)
  })
  assert_true(glide_matches(220.0, 440.0, 0.02))
  assert_true(glide_matches(20.0, 18000.0, 0.1))
  assert_true(glide_matches(-23999.0, 23999.0, 0.02))
}

///|
test "with a time near zero a glide lands on its target on the first tick, across any two steps" {
  let smoothing = @float_voice.Smoothing::of_seconds(1.0e-9, RATE).unwrap()
  for
    pair in [
      (0, 2147483647),
      (2147483647, -2147483648),
      (-2147483648, 2147483647),
      (100, 16777217),
      (-16777217, 3),
      (0, 16777217),
      (0, -16777217),
    ] {
    let glide = @float_voice.StepSmoother(
      @float_voice.StepQ32::of_units(pair.0),
      smoothing~,
    )
    let target = @float_voice.StepQ32::of_units(pair.1)
    glide.set_target(target)
    assert_eq(glide.tick(), target)
  }
}

///|
test "the slowest smoothing accepted still lands a glide of one unit" {
  let glide = @float_voice.StepSmoother(
    @float_voice.StepQ32::of_units(0),
    smoothing=@float_voice.Smoothing::of_seconds(349.0, RATE).unwrap(),
  )
  let target = @float_voice.StepQ32::of_units(1)
  glide.set_target(target)
  // In exact arithmetic the carry reaches one unit after 349 · 48000 ticks.
  let mut ticks = 0
  while glide.current() != target && ticks < 40_000_000 {
    ignore(glide.tick())
    ticks += 1
  }
  assert_eq(glide.current(), target)
}

///|
/// A glide of `seconds` from 220 to 440 Hz: the ticks until 1/e of the
/// distance remains, over the ideal `seconds · rate`, and its last jump in
/// Q0.32 units.
fn slow_glide(seconds : Double) -> (Double, Int32) {
  let glide = @float_voice.StepSmoother(
    @float_voice.StepQ32::from_turns(220.0 / RATE),
    smoothing=@float_voice.Smoothing::of_seconds(seconds, RATE).unwrap(),
  )
  let target = @float_voice.StepQ32::from_turns(440.0 / RATE)
  glide.set_target(target)
  let start = (target.units() - glide.current().units()).to_double()
  let mut ticks = 0
  let mut constant = 0.0
  let mut previous = glide.current()
  while glide.current() != target {
    previous = glide.current()
    ignore(glide.tick())
    ticks += 1
    let left = (target.units() - glide.current().units()).to_double()
    if constant == 0.0 && left <= start * @math.exp(-1.0) {
      constant = ticks.to_double() / (seconds * RATE)
    }
  }
  (constant, target.units() - previous.units())
}

///|
test "glides of 20 ms, 1 s and 10 s keep their time constant within 1 % and end with a jump of at most one unit" {
  for seconds in [0.02, 1.0, 10.0] {
    let (constant, jump) = slow_glide(seconds)
    assert_true((constant - 1.0).abs() <= 0.01)
    assert_true(jump.abs() <= 1)
  }
}

///|
test "measured: the time constant of a 10 s glide, against the ideal" {
  inspect(
    one_decimal((slow_glide(10.0).0 - 1.0) * 1.0e5),
    content=(
      #|0.0
    ),
  )
}
