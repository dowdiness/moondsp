///|
test "filters are equal only with the same input, mode, cutoff and resonance" {
  let filter = @model.DspNode::Biquad(input=0, mode=LowPass, cutoff=1, q=0.7)
  assert_eq(filter == Biquad(input=0, mode=LowPass, cutoff=1, q=0.7), true)
  for
    other in [
      @model.DspNode::Biquad(input=2, mode=LowPass, cutoff=1, q=0.7),
      Biquad(input=0, mode=HighPass, cutoff=1, q=0.7),
      Biquad(input=0, mode=LowPass, cutoff=2, q=0.7),
      Biquad(input=0, mode=LowPass, cutoff=1, q=0.8),
    ] {
    assert_eq(filter == other, false)
  }
}
