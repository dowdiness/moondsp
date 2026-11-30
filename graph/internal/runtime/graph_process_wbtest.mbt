///|
test "a frequency signal that is not finite gives 0.0 and keeps the phase" {
  let osc = @dsp.Oscillator()
  let rate = @dsp.SampleRate(48000.0)
  for freq_hz in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_eq(
      tick_frequency_signal(osc, @dsp.Waveform::Saw, freq_hz, rate),
      0.0,
    )
  }
  assert_eq(osc.phase(), 0.0)
  // The next valid sample plays normally: a saw starts at -1.
  assert_eq(tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, rate), -1.0)
  assert_eq(osc.phase(), 440.0 / 48000.0)
}
