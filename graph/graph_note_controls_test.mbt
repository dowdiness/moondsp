///|
/// A saw through two filters: key 0 sets the first cutoff and, a hundred
/// times larger, the second; key 1 sets the second filter's Q.
fn two_filters(
  ctx : @dsp.DspContext,
) -> (@graph.BoundTemplate[Int32], @graph.Dsp[Int32]) raise {
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      @graph.GraphDocument::of([
        ("osc", @graph.DspNode::oscillator(Saw, 220.0)),
        (
          "f1",
          @graph.DspNode::biquad(
            input="osc",
            mode=LowPass,
            cutoff_hz=3000.0,
            q=0.7,
          ),
        ),
        (
          "f2",
          @graph.DspNode::biquad(
            input="f1",
            mode=LowPass,
            cutoff_hz=6000.0,
            q=0.7,
          ),
        ),
        ("out", @graph.DspNode::output("f2")),
      ]),
    ),
    [
      @graph.ControlBinding::graph(key=0, node="f1", param=Cutoff),
      @graph.ControlBinding::graph(key=1, node="f2", param=Q),
      @graph.ControlBinding::graph(key=0, node="f2", param=Cutoff, scale=100.0),
    ],
  )
  (template, @graph.Dsp::compile(template, ctx))
}

///|
test "an onset names the first binding in binding order that refuses, and changes nothing" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let (template, graph) = two_filters(ctx)
  let (_, reference) = two_filters(ctx)
  let controls = graph.note_controls()
  let onset : @graph.ControlBatch[Int32] = @graph.ControlBatch(2)
  // Key 0's second target refuses 300 Hz × 100, but key 1's Q binding comes
  // first in binding order.
  onset.push(template.slot(0).unwrap(), 300.0)
  onset.push(template.slot(1).unwrap(), -1.0)
  assert_eq(controls.onset(onset), Some(InvalidParamValue))
  assert_eq(
    controls.last_rejection(),
    Some(InvalidParamValue(1, "f2", Q, -1.0)),
  )
  let out = ctx.make_buffer()
  let expected = ctx.make_buffer()
  graph.process(ctx, out)
  reference.process(ctx, expected)
  for i in 0..<out.length() {
    assert_eq(out.get(i), expected.get(i))
  }
  onset.clear()
  onset.push(template.slot(0).unwrap(), 300.0)
  assert_eq(controls.onset(onset), Some(InvalidParamValue))
  assert_eq(
    controls.last_rejection(),
    Some(InvalidParamValue(0, "f2", Cutoff, 30000.0)),
  )
}
