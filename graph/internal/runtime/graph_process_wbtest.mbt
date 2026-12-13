///|
test "a frequency signal that is not finite gives 0.0 and keeps the phase" {
  let osc = @dsp.Oscillator()
  let period = Float::from_double(1.0 / 48000.0)
  let zero : Float = 0.0
  for freq_hz in [zero / zero, 1.0 / zero, -1.0 / zero] {
    assert_eq(
      tick_frequency_signal(osc, @dsp.Waveform::Saw, freq_hz, period),
      0.0,
    )
  }
  assert_eq(osc.phase(), 0.0)
  // The next valid sample plays normally: a saw starts at -1, and the phase
  // moves by the step of 440 · period turns, converted in `Float`.
  assert_eq(tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, period), -1.0)
  assert_eq(
    osc.phase(),
    @dsp.PhaseStep::from_float_turns(440.0 * period).turns(),
  )
}
