///|
test "bench/dsp/resting_ramp_vs_smoother" (b : @bench.T) {
  let rate = SampleRate::SampleRate(48000.0)
  let step = PhaseStep::PhaseStep(440.0, rate)
  let ramp = ParamRamp(step, duration=RampTime::from_valid(0.003, rate))
  let smoother = ParamSmoother(
    step,
    smoothing=SmoothingTime::from_valid(0.003, rate),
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
  let low = PhaseStep::PhaseStep(110.0, rate)
  let high = PhaseStep::PhaseStep(880.0, rate)
  let ramp = ParamRamp(low, duration=RampTime::from_valid(1.0, rate))
  let smoother = ParamSmoother(
    low,
    smoothing=SmoothingTime::from_valid(1.0, rate),
  )
  b.bench(name="ramp_move_4096", () => {
    ramp.reset(low)
    ramp.set_target(high)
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
