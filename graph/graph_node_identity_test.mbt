///|
fn identity_context() -> DspContext raise {
  DspContext(sample_rate=SampleRate(48000.0), block_size=64)
}

///|
/// The last block a fresh `doc` renders after `blocks` blocks.
fn identity_reference(
  doc : @graph.GraphDocument,
  blocks : Int32,
) -> Array[Double] raise {
  let ctx = identity_context()
  let dsp = @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(doc), ctx).unwrap()
  let out = AudioBuffer::filled(64)
  for _ in 0..<blocks {
    dsp.process(ctx, out)
  }
  Array::makei(64, i => out.get(i))
}

///|
fn identity_block(out : AudioBuffer) -> Array[Double] {
  Array::makei(64, i => out.get(i))
}

///|
test "deleting a node keeps every surviving node's state" {
  let doc = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Saw, 440.0)),
    ("trim", @graph.DspNode::gain("osc", 1.0)),
    ("out", @graph.DspNode::output("trim")),
  ])
  let ctx = identity_context()
  let controller = @graph.DspTopologyController::from_document(doc, ctx).unwrap()
  let out = AudioBuffer::filled(64)
  for _ in 0..<99 {
    controller.process(ctx, out)
  }
  assert_true(
    controller.queue_topology_edit(
      @graph.GraphTopologyEdit::delete_node(
        "trim",
        retarget="out",
        slot=Input0,
        replacement="osc",
      ),
    )
    is Ok(_),
  )
  controller.process(ctx, out)
  let without_trim = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Saw, 440.0)),
    ("out", @graph.DspNode::output("osc")),
  ])
  // The oscillator continues its phase: a restart would render block 1 again.
  assert_eq(identity_block(out), identity_reference(without_trim, 100))
}

///|
test "a binding follows its node's name across an edit" {
  let doc = @graph.GraphDocument::of([
    ("low", @graph.DspNode::oscillator(Sine, 220.0)),
    ("trim", @graph.DspNode::gain("low", 1.0)),
    ("high", @graph.DspNode::oscillator(Sine, 330.0)),
    ("sum", @graph.DspNode::mix("trim", "high")),
    ("out", @graph.DspNode::output("sum")),
  ])
  let edited = doc.edit([
    @graph.GraphTopologyEdit::delete_node(
      "trim",
      retarget="sum",
      slot=Input0,
      replacement="low",
    ),
  ])
  let template = @graph.AnalyzedGraph::analyze(edited)
  let map = @graph.BoundTemplate::of(template, [
      @graph.ControlBinding::graph(key="pitch", node="high", param=Frequency),
    ])
    .unwrap()
    .bindings()
  let dsp = @graph.Dsp::compile(template, identity_context()).unwrap()
  let controls = { "pitch": 440.0 }
  assert_true(
    dsp.apply_controls(map.resolve_controls(key => controls.get(key))) is Ok(_),
  )
  let out = AudioBuffer::filled(64)
  dsp.process(identity_context(), out)
  let expected = @graph.GraphDocument::of([
    ("low", @graph.DspNode::oscillator(Sine, 220.0)),
    ("high", @graph.DspNode::oscillator(Sine, 440.0)),
    ("sum", @graph.DspNode::mix("low", "high")),
    ("out", @graph.DspNode::output("sum")),
  ])
  assert_eq(identity_block(out), identity_reference(expected, 1))
}
