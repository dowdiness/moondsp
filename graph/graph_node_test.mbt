///|
test "DspNode equality treats NaN as a stable authoring sentinel" {
  let left = @graph.DspNode::constant(0.0 / 0.0)
  let right = @graph.DspNode::constant(0.0 / 0.0)
  assert_true(left == right)
}

///|
test "DspNode equality normalizes signed zero" {
  let left = @graph.DspNode::gain("src", -0.0)
  let right = @graph.DspNode::gain("src", 0.0)
  assert_true(left == right)
}

///|
test "DspNode equality still distinguishes finite authoring values" {
  let left = @graph.DspNode::gain("src", 0.5)
  let right = @graph.DspNode::gain("src", 0.75)
  assert_false(left == right)
}
