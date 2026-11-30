///|
test "wrap_phase keeps phases in [0, 1)" {
  assert_eq(wrap_phase(0.0), 0.0)
  assert_eq(wrap_phase(0.25), 0.25)
  assert_eq(wrap_phase(1.0), 0.0)
  assert_eq(wrap_phase(2.25), 0.25)
  assert_eq(wrap_phase(-0.75), 0.25)
  // A tiny negative phase rounds to exactly 1.0 when wrapped; that is 0.0.
  assert_eq(wrap_phase(-1UL.reinterpret_as_double()), 0.0)
  assert_true(wrap_phase(0.0 / 0.0).is_nan())
  assert_true(wrap_phase(1.0 / 0.0).is_nan())
}

///|
test "a tiny negative step wraps the phase to 0" {
  let oscillator = Oscillator()
  let _ = oscillator.tick(phase_increment=-1UL.reinterpret_as_double())
  assert_eq(oscillator.phase(), 0.0)
}

///|
test "process_waveform writes silence when the phase step overflows" {
  let oscillator = Oscillator()
  // 1e308 / 1e-308 overflows: silence, and the phase is left alone.
  let context = DspContext(sample_rate=1.0e-308, block_size=4)
  let output = AudioBuffer::filled(4, init=1.0)
  oscillator.process_waveform(
    context~,
    output~,
    waveform=Waveform::Sine,
    freq_hz=1.0e308,
  )
  assert_true(output.every(sample => sample == 0.0))
  assert_eq(oscillator.phase(), 0.0)
}
