///|
test "bench/dsp/resting_ramp_vs_smoother" (b : @bench.T) {
  let rate = SampleRate::SampleRate(48000.0)
  let step = PhaseStep::from_hz(440.0, rate)
  let ramp = Ramp(0.5, duration=RampTime::assume_valid_seconds(0.003, rate))
  let smoother = StepSmoother(
    step,
    smoothing=SmoothingTime::assume_valid_seconds(0.003, rate),
  )
  b.bench(name="ramp_rest_4096", () => {
    for _ in 0..<4096 {
      b.keep(ramp.tick())
    }
  })
  b.bench(name="smoother_rest_4096", () => {
    for _ in 0..<4096 {
      b.keep(smoother.tick())
    }
  })
}

///|
test "bench/dsp/moving_ramp_vs_smoother" (b : @bench.T) {
  let rate = SampleRate::SampleRate(48000.0)
  let low = PhaseStep::from_hz(110.0, rate)
  let high = PhaseStep::from_hz(880.0, rate)
  let ramp = Ramp(0.0, duration=RampTime::assume_valid_seconds(1.0, rate))
  let smoother = StepSmoother(
    low,
    smoothing=SmoothingTime::assume_valid_seconds(1.0, rate),
  )
  b.bench(name="ramp_move_4096", () => {
    ramp.reset(0.0)
    ramp.set_target(1.0)
    for _ in 0..<4096 {
      b.keep(ramp.tick())
    }
  })
  b.bench(name="smoother_move_4096", () => {
    smoother.reset(low)
    smoother.set_target(high)
    for _ in 0..<4096 {
      b.keep(smoother.tick())
    }
  })
}
