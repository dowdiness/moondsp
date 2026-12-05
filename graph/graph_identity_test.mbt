///|
test "GraphDocument rejects duplicate names" {
  try
    @graph.GraphDocument::of([
      ("dup", @graph.DspNode::constant(1.0)),
      ("dup", @graph.DspNode::output("dup")),
    ])
  catch {
    @graph.GraphDocumentError::DuplicateNodeId(value) =>
      inspect(value, content="dup")
    _ => fail("expected duplicate node id error")
  } noraise {
    _ => fail("expected duplicate node id error")
  }
}

///|
test "a delay whose maximum delay exceeds a delay line's capacity at the rate fails to compile" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  for max_delay in [1.0e300, 1.0e6, 16777217.0 / STANDARD_SAMPLE_RATE] {
    let document = @graph.GraphDocument::of([
      ("src", @graph.DspNode::constant(1.0)),
      ("echo", @graph.DspNode::delay(input="src", max_delay~, delay=0.0)),
      ("out", @graph.DspNode::output("echo")),
    ])
    let template = unbound(@graph.AnalyzedGraph::analyze(document))
    let refused = try @graph.Dsp::compile(template, context) catch {
      error => Some(error)
    } noraise {
      _ => None
    }
    @debug.assert_eq(
      refused,
      Some(
        @graph.GraphCompileError::InvalidParamValue(
          "echo",
          Delay,
          DelayTime,
          0.0,
        ),
      ),
    )
  }
  ignore(
    @graph.Dsp::compile(
      unbound(
        @graph.AnalyzedGraph::analyze(
          @graph.GraphDocument::of([
            ("src", @graph.DspNode::constant(1.0)),
            (
              "echo",
              @graph.DspNode::delay(input="src", max_delay=1.0, delay=0.0),
            ),
            ("out", @graph.DspNode::output("echo")),
          ]),
        ),
      ),
      context,
    ),
  )
}
