///|
test "node_accepts_param: Constant accepts Value" {
  let node = @graph.DspNode::constant(1.0)
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::Value))
}

///|
test "node_accepts_param: Constant rejects Frequency" {
  let node = @graph.DspNode::constant(1.0)
  assert_false(@graph.node_accepts_param(node, @graph.GraphParam::Frequency))
}

///|
test "node_accepts_param: Biquad accepts Cutoff and Q" {
  let node = @graph.DspNode::biquad(
    input="src",
    mode=BiquadMode::LowPass,
    cutoff_hz=1000.0,
    q=0.707,
  )
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::Cutoff))
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::Q))
}

///|
test "node_accepts_param: Delay accepts Feedback and DelayTime" {
  let node = @graph.DspNode::delay(input="src", max_delay=0.128, delay=0.0)
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::Feedback))
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::DelayTime))
  assert_false(@graph.node_accepts_param(node, @graph.GraphParam::Q))
}

///|
test "node_accepts_param: Output rejects all params" {
  let node = @graph.DspNode::output("src")
  assert_false(@graph.node_accepts_param(node, @graph.GraphParam::Value))
  assert_false(@graph.node_accepts_param(node, @graph.GraphParam::DelayTime))
}

///|
test "node_accepts_param: FM oscillator rejects Frequency" {
  let node = @graph.DspNode::oscillator_from("freq", Waveform::Sine)
  assert_false(@graph.node_accepts_param(node, @graph.GraphParam::Frequency))
}

///|
test "node_accepts_param: non-FM oscillator accepts Frequency" {
  let node = @graph.DspNode::oscillator(Waveform::Sine, 440.0)
  assert_true(@graph.node_accepts_param(node, @graph.GraphParam::Frequency))
}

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
