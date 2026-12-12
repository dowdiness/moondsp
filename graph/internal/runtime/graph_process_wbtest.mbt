///|
test "a frequency signal that is not finite gives 0.0 and keeps the phase" {
  let osc = @dsp.Oscillator()
  let period = sample_period(@dsp.SampleRate(48000.0))
  let zero : Float = 0.0
  for freq_hz in [zero / zero, 1.0 / zero, -1.0 / zero] {
    assert_eq(
      tick_frequency_signal(osc, @dsp.Waveform::Saw, freq_hz, period),
      0.0,
    )
  }
  assert_eq(osc.phase(), 0.0)
  // The next valid sample plays normally: a saw starts at -1, and the phase
  // moves by 440 / 48000 turn, within the binary32 product and one unit.
  assert_eq(tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, period), -1.0)
  assert_true((osc.phase() - 440.0 / 48000.0).abs() <= 1.0e-9)
}
