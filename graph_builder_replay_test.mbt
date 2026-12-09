///|
test "replay: Constant+Mul through Eval" {
  let document = @moondsp.Patch([
    ("left", @moondsp.Node::constant(3.0)),
    ("right", @moondsp.Node::constant(4.0)),
    ("product", @moondsp.Node::mul("left", "right")),
  ])
  let result : Eval = @moondsp.replay(document, root="product").unwrap()
  @debug.assert_eq(result.value, 12.0)
}

///|
test "replay: Gain+Clip+Output through Eval" {
  let document = @moondsp.Patch([
    ("source", @moondsp.Node::constant(5.0)),
    ("gain", @moondsp.Node::gain("source", 0.5)),
    ("clip", @moondsp.Node::clip("gain", 2.0)),
    ("out", @moondsp.Node::output("clip")),
  ])
  let result : Eval = @moondsp.replay(document, root="out").unwrap()
  // 5.0 * 0.5 = 2.5, clipped to 2.0
  @debug.assert_eq(result.value, 2.0)
}

///|
test "replay: tagless -> GraphBuilder -> replay roundtrip" {
  let a : @moondsp.GraphBuilder = @moondsp.ArithSym::constant(3.0)
  let b : @moondsp.GraphBuilder = @moondsp.ArithSym::constant(4.0)
  let product : @moondsp.GraphBuilder = @moondsp.ArithSym::mul(a, b)
  let result : Eval = @moondsp.replay(product.patch(), root="n2").unwrap()
  @debug.assert_eq(result.value, 12.0)
}

///|
test "replay: the named root, not the last entry" {
  let document = @moondsp.Patch([
    ("left", @moondsp.Node::constant(3.0)),
    ("right", @moondsp.Node::constant(4.0)),
    ("product", @moondsp.Node::mix("left", "right")),
    ("unused", @moondsp.Node::constant(9.0)),
  ])
  let result : Eval = @moondsp.replay(document, root="product").unwrap()
  @debug.assert_eq(result.value, 7.0)
  let left : Eval = @moondsp.replay(document, root="left").unwrap()
  @debug.assert_eq(left.value, 3.0)
  let missing : Eval? = @moondsp.replay(document, root="ghost")
  assert_true(missing is None)
}
