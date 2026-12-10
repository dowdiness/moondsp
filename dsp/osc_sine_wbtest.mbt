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
  let _ = oscillator.tick_sine(
    step=PhaseStep(-1UL.reinterpret_as_double(), SampleRate(1.0)),
  )
  assert_eq(oscillator.phase(), 0.0)
}
