///|
test "a frequency signal without a finite phase step gives 0.0 and keeps the phase" {
  let osc = @dsp.Oscillator()
  for freq_hz in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0, 1.0e308] {
    assert_eq(
      tick_frequency_signal(osc, @dsp.Waveform::Saw, freq_hz, 1.0e-308),
      0.0,
    )
  }
  assert_eq(osc.phase(), 0.0)
  // The next valid sample plays normally: a saw starts at -1.
  assert_eq(
    tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, 48000.0),
    -1.0,
  )
  assert_eq(osc.phase(), 440.0 / 48000.0)
}
