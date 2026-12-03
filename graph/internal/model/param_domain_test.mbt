///|
test "projecting any value lands in the domain" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let domains : Array[@model.ParamDomain] = [
    Finite,
    NonNegative,
    UnitInterval,
    Positive,
    Cutoff,
    Feedback,
    DelayTime(0.01),
  ]
  let values = [
    -1.0 / 0.0,
    -1.0e308,
    -1.0,
    0.0,
    1.0e-320,
    0.5,
    1.0,
    2.5,
    0.0096,
    24000.0,
    30000.0,
    1.0e308,
    1.0 / 0.0,
    0.0 / 0.0,
  ]
  for domain in domains {
    for value in values {
      let projected = domain.project(value, sample_rate)
      assert_true(
        domain.contains(projected, sample_rate),
        msg="\{@debug.to_string(domain)} projects \{value} to \{projected}",
      )
      if domain.contains(value, sample_rate) {
        assert_eq(projected, value)
      }
    }
  }
  // The cutoff stays below the Nyquist frequency, however high it is set.
  assert_true(
    @model.ParamDomain::Cutoff.project(30000.0, sample_rate) < 24000.0,
  )
}
