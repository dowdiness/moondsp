// The Double smoother with its weight checked once, against `dsp`'s.

///|
fn step_hz(bits : UInt32) -> Double {
  ((bits % 4800001).reinterpret_as_int() - 2400000).to_double() / 100.0
}

///|
test "a weight checked once leaves every smoothed PhaseStep the production value" {
  @qc.quick_check_fn((input : (UInt32, Array[(UInt32, UInt32)])) => {
    let (seconds_bits, moves) = input
    // Mostly short times, 0 to 2 ms, so most glides reach their last tick,
    // where the variant takes the target as `toward`'s clamps do.
    let seconds = (seconds_bits % 2001).reinterpret_as_int().to_double() / 1.0e6
    let start = @dsp.PhaseStep::from_valid(step_hz(seconds_bits), rate48())
    let production = @dsp.ParamSmoother(
      start,
      smoothing=@dsp.SmoothingTime::from_valid(seconds, rate48()),
    )
    let variant = @study.StepSmootherDouble(
      start.turns(),
      seconds~,
      sample_rate=RATE,
    )
    let mut same = true
    for retarget in moves {
      let target = @dsp.PhaseStep::from_valid(step_hz(retarget.0), rate48())
      production.set_target(target)
      variant.set_target(target.turns())
      for _ in 0..<(retarget.1 % 2000).reinterpret_as_int() {
        same = same &&
          production.tick().turns().reinterpret_as_uint64() ==
          variant.tick().reinterpret_as_uint64()
      }
    }
    same
  })
}
