///|
test "replay: Constant+Mul through Eval" {
  let document = @moondsp.GraphDocument::of([
    ("left", @moondsp.DspNode::constant(3.0)),
    ("right", @moondsp.DspNode::constant(4.0)),
    ("product", @moondsp.DspNode::mul("left", "right")),
  ])
  let result : Eval = @moondsp.replay(document).unwrap()
  @debug.assert_eq(result.value, 12.0)
}

///|
test "replay: Gain+Clip+Output through Eval" {
  let document = @moondsp.GraphDocument::of([
    ("source", @moondsp.DspNode::constant(5.0)),
    ("gain", @moondsp.DspNode::gain("source", 0.5)),
    ("clip", @moondsp.DspNode::clip("gain", 2.0)),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let result : Eval = @moondsp.replay(document).unwrap()
  // 5.0 * 0.5 = 2.5, clipped to 2.0
  @debug.assert_eq(result.value, 2.0)
}

///|
test "replay: tagless -> GraphBuilder -> replay roundtrip" {
  let a : @moondsp.GraphBuilder = @moondsp.ArithSym::constant(3.0)
  let b : @moondsp.GraphBuilder = @moondsp.ArithSym::constant(4.0)
  let product : @moondsp.GraphBuilder = @moondsp.ArithSym::mul(a, b)
  let result : Eval = @moondsp.replay(product.document()).unwrap()
  @debug.assert_eq(result.value, 12.0)
}
