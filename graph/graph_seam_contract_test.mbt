///|
/// Seam contract for the one canonical authoring->runtime crossing, ADR-0010.
///
/// `AnalyzedGraph::analyze(GraphDocument)` is the single boundary between the
/// authoring model and the runtime. The analyzed template is reusable and
/// immutable: optimization runs once per template, and the same value can be
/// compiled repeatedly.
test "seam contract: one analyzed AnalyzedGraph compiles into independent deterministic graphs" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=64,
  )
  let doc = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Saw, 220.0)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="osc",
        mode=BiquadMode::LowPass,
        cutoff_hz=1000.0,
        q=0.707,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])
  let template = @graph.AnalyzedGraph::analyze(doc)
  let compiled_a = @graph.AudioPatch::compile(unbound(template), context)
  let compiled_b = @graph.AudioPatch::compile(unbound(template), context)
  let out_a = compiled_a.left()
  let out_b = compiled_b.left()
  compiled_a.process(context)
  compiled_b.process(context)
  assert_true(buffers_identical(out_a, out_b, 64))
  let all_finite = for s in 0..<64 {
    if !out_a.get(s).is_finite() {
      break false
    }
  } nobreak {
    true
  }
  assert_true(all_finite)
}

///|
/// Stereo compilation needs a stereo output. Reusing the analyzed graph must
/// still construct independent histories for every stereo instance.
test "seam contract: one analyzed AnalyzedGraph compiles into independent deterministic stereo graphs" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=64,
  )
  let doc = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Saw, 220.0)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="osc",
        mode=BiquadMode::LowPass,
        cutoff_hz=1000.0,
        q=0.707,
      ),
    ),
    ("pan", @graph.DspNode::pan("filter", PAN_CENTER)),
    ("out", @graph.DspNode::output("pan")),
  ])
  let template = @graph.AnalyzedGraph::analyze(doc)
  let compiled_a = @graph.AudioPatch::compile(unbound(template), context)
  let compiled_b = @graph.AudioPatch::compile(unbound(template), context)
  let left_a = compiled_a.left()
  let right_a = compiled_a.right()
  let left_b = compiled_b.left()
  let right_b = compiled_b.right()
  compiled_a.process(context)
  compiled_b.process(context)
  assert_true(buffers_identical(left_a, left_b, 64))
  assert_true(buffers_identical(right_a, right_b, 64))
  let all_finite = for s in 0..<64 {
    if !left_a.get(s).is_finite() || !right_a.get(s).is_finite() {
      break false
    }
  } nobreak {
    true
  }
  assert_true(all_finite)
}
