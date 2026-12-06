///|
test "bench/dsp/resting_ramp_vs_smoother" (b : @bench.T) {
  let rate = SampleRate::SampleRate(48000.0)
  let step = PhaseStep::PhaseStep(440.0, rate)
  let ramp = ParamRamp(step, length=StageLength::or_abort(0.003, rate))
  let smoother = ParamSmoother(
    step,
    smoothing=SmoothingTime::or_abort(0.003, rate),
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
