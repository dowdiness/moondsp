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
test "a tiny negative step wraps the phase to 0, and an overflowing step is rejected" {
  let oscillator = Oscillator()
  let _ = oscillator.tick(freq_hz=-1UL.reinterpret_as_double(), sample_rate=1.0)
  assert_eq(oscillator.phase(), 0.0)
  ignore(oscillator.tick(freq_hz=12000.0, sample_rate=48000.0))
  assert_eq(oscillator.phase(), 0.25)
  // 1e308 / 1e-308 overflows: no sample, and the phase is left alone.
  assert_eq(oscillator.tick(freq_hz=1.0e308, sample_rate=1.0e-308), 0.0)
  assert_eq(oscillator.phase(), 0.25)
  oscillator.reset()
  assert_eq(oscillator.tick(freq_hz=440.0, sample_rate=48000.0), 0.0)
}
