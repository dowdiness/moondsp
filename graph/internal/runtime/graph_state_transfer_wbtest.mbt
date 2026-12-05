///|
test "position and held_of find a name and a tap, and None for neither" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  // `sum` reads `echo`, a later node: a feedback edge whose tap is `echo`.
  let nodes = [
    DspNode::noise(42U),
    DspNode::mix(0, 2),
    DspNode::delay(
      input=1,
      max_delay=512.0 / 48000.0,
      delay=200.0 / 48000.0,
      feedback=0.4,
    ),
    DspNode::output(2),
  ]
  let names : FixedArray[String] = ["src", "sum", "echo", "out"]
  let graph = compile_raw(nodes, names, context, Mono)
  assert_true(graph.position("echo") is Some(2))
  assert_true(graph.position("missing") is None)
  assert_true(graph.held_of(graph.index_map[2].unwrap()) is Some(0))
  assert_true(graph.held_of(graph.index_map[0].unwrap()) is None)
}
