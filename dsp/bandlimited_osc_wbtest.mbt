///|
test "pulse and square stay bounded and click-free with the phase 1 ULP below width" {
  // Steps are whole units of 2⁻³² turn, so no step sum lands 1 ULP below a
  // width; the phase is set directly, where wrapping `phase - width + 1.0`
  // rounds to 1.0.
  let step = PhaseStep::from_valid(440.0, SampleRate(48000.0))
  let probes : Array[(Double, Double)] = [
    (0.5, 0.49999999999999994),
    (0.25, 0.24999999999999997),
    (0.01, 0.009999999999999998),
    (0.99, 0.9899999999999999),
  ]
  for probe in probes {
    let (width, phase_just_below) = probe
    let osc = BandLimitedOscillator()
    osc.phase = phase_just_below
    let out = osc.tick_pulse(step~, pulse_width=PulseWidth(width))
    assert_true(out.is_finite())
    assert_true(out >= -1.0 && out <= 1.0)
    // Right before the falling edge, PolyBLEP smoothly crosses near 0.0 (not +2.0).
    assert_true(out.abs() < 0.05)
  }
}
