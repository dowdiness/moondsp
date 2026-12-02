///|
fn editor_preview_base_doc() -> @moondsp.GraphDocument raise @moondsp.GraphDocumentError {
  @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("gain", @moondsp.DspNode::gain("osc", 0.3)),
    ("out", @moondsp.DspNode::output("gain")),
  ])
}

///|
test "editor preview handoff: stages topology replacement and parameter update" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let active_doc = editor_preview_base_doc()
  let active_runtime = @moondsp.Dsp::compile(
    @moondsp.AnalyzedGraph::analyze(active_doc),
    ctx,
  ).unwrap()
  let preview = @moondsp.DspHotSwap::from_graph(
    active_runtime,
    crossfade_samples=16,
  )

  let replacement_doc = active_doc.edit([
    @moondsp.GraphTopologyEdit::Insert(
      "clip",
      @moondsp.DspNode::clip("gain", 0.75),
    ),
    @moondsp.GraphTopologyEdit::Replace("out", @moondsp.DspNode::output("clip")),
  ])
  let replacement_template = @moondsp.AnalyzedGraph::analyze(replacement_doc)
  let replacement_bindings = @moondsp.BoundTemplate::of(replacement_template, [
      @moondsp.ControlBinding::graph(
        key="gain",
        node="gain",
        param=@moondsp.GraphParam::Amount,
      ),
    ])
    .unwrap()
    .bindings()
  @debug.assert_eq(replacement_bindings.length(), 1)

  let replacement_runtime = @moondsp.Dsp::compile(replacement_template, ctx).unwrap()
  preview.queue_swap(replacement_runtime).unwrap()

  // Parameter-only UI edits target the named node and are applied as controls,
  // not as graph recompiles. Because a hot-swap is pending, the runtime
  // validates and applies this batch to both graphs transactionally.
  let gain_control = @moondsp.GraphControl::set_param(
    "gain",
    @moondsp.GraphParam::Amount,
    0.2,
  )
  preview.apply_control(gain_control).unwrap()

  let output = @moondsp.AudioBuffer::filled(16)
  preview.process(ctx, output)
  assert_true(output.all(fn(sample) { @moondsp.is_finite(sample) }))
}

///|
test "editor preview handoff: failed candidate maps diagnostics to stable ids" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let last_good = @moondsp.Dsp::compile_result(
    @moondsp.AnalyzedGraph::analyze(
      @moondsp.GraphDocument::of([
        ("constant", @moondsp.DspNode::constant(0.25)),
        ("out", @moondsp.DspNode::output("constant")),
      ]),
    ),
    ctx,
  ).unwrap()
  let candidate = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "lpf",
      @moondsp.DspNode::biquad(
        input="osc",
        mode=LowPass,
        cutoff_hz=30000.0,
        q=0.707,
      ),
    ),
    ("out", @moondsp.DspNode::output("lpf")),
  ])

  match
    @moondsp.Dsp::compile_result(
      @moondsp.AnalyzedGraph::analyze(candidate),
      ctx,
    ) {
    Err(@moondsp.GraphCompileError::InvalidParamValue(node, kind, param, value)) => {
      @debug.assert_eq(node, "lpf")
      @debug.assert_eq(kind, @moondsp.DspNodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.GraphParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid preview candidate to report InvalidParamValue")
  }

  // The failed candidate must not replace the previous preview runtime.
  let output = @moondsp.AudioBuffer::filled(16)
  last_good.process(ctx, output)
  @debug.assert_eq(output.get(0), 0.25)
}
