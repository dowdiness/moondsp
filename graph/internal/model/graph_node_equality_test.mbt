///|
test "filters are equal only with the same input, mode, cutoff and resonance" {
  let filter = @model.DspNode::Filter(input=0, mode=LowPass, cutoff=1, q=0.7)
  assert_eq(filter == Filter(input=0, mode=LowPass, cutoff=1, q=0.7), true)
  for
    other in [
      @model.DspNode::Filter(input=2, mode=LowPass, cutoff=1, q=0.7),
      Filter(input=0, mode=HighPass, cutoff=1, q=0.7),
      Filter(input=0, mode=LowPass, cutoff=2, q=0.7),
      Filter(input=0, mode=LowPass, cutoff=1, q=0.8),
    ] {
    assert_eq(filter == other, false)
  }
}

///|
test "bends are equal only with the same input, curve and amount" {
  let bend = @model.DspNode::Waveshape(input=0, curve=Warm, amount=1)
  assert_eq(bend == Waveshape(input=0, curve=Warm, amount=1), true)
  for
    other in [
      @model.DspNode::Waveshape(input=2, curve=Warm, amount=1),
      Waveshape(input=0, curve=Fold, amount=1),
      Waveshape(input=0, curve=Warm, amount=2),
    ] {
    assert_eq(bend == other, false)
  }
}
