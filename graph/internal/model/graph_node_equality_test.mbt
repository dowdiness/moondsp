///|
test "filters are equal only with the same input, mode, cutoff and resonance" {
  let filter = @model.DspNode::BiquadFrom(
    input=0,
    mode=LowPass,
    cutoff=1,
    q=0.7,
  )
  assert_eq(filter == BiquadFrom(input=0, mode=LowPass, cutoff=1, q=0.7), true)
  for
    other in [
      @model.DspNode::BiquadFrom(input=2, mode=LowPass, cutoff=1, q=0.7),
      BiquadFrom(input=0, mode=HighPass, cutoff=1, q=0.7),
      BiquadFrom(input=0, mode=LowPass, cutoff=2, q=0.7),
      BiquadFrom(input=0, mode=LowPass, cutoff=1, q=0.8),
      Biquad(input=0, mode=LowPass, cutoff=1.0, q=0.7),
    ] {
    assert_eq(filter == other, false)
  }
}
