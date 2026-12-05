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
    keyed(@moondsp.AnalyzedGraph::analyze(active_doc), [Param("gain", Amount)]),
    ctx,
  )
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
  let replacement_template = keyed(
    @moondsp.AnalyzedGraph::analyze(replacement_doc),
    [Param("gain", Amount)],
  )
  @debug.assert_eq(replacement_template.bindings().length(), 1)

  let replacement_runtime = @moondsp.Dsp::compile(replacement_template, ctx)
  preview.queue_swap(replacement_runtime)

  // Parameter-only UI edits address a bound key and are applied as controls,
  // not as graph recompiles. Because a hot-swap is pending, the runtime
  // checks and applies this batch to both graphs transactionally.
  assert_true(preview.set(Param("gain", Amount), 0.2) is None)

  preview.process(ctx)
  assert_true(preview.left().all(fn(sample) { @moondsp.is_finite(sample) }))
}

///|
test "editor preview handoff: a refused edit names its reason" {
  let refused = try
    editor_preview_base_doc().edit([
      @moondsp.GraphTopologyEdit::Delete("missing"),
    ])
  catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  let reason : @moondsp.GraphTopologyEditError = UnknownNode("missing")
  @debug.assert_eq(refused, Some(Topology(0, reason)))
}

///|
test "editor preview handoff: failed candidate maps diagnostics to stable ids" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let last_good = @moondsp.Dsp::compile(
    keyed(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(0.25)),
          ("out", @moondsp.DspNode::output("constant")),
        ]),
      ),
      [],
    ),
    ctx,
  )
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

  let template = keyed(@moondsp.AnalyzedGraph::analyze(candidate), [])
  match (Ok(@moondsp.Dsp::compile(template, ctx)) catch { e => Err(e) }) {
    Err(@moondsp.GraphCompileError::InvalidParamValue(node, kind, param, value)) => {
      @debug.assert_eq(node, "lpf")
      @debug.assert_eq(kind, @moondsp.DspNodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.GraphParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid preview candidate to report InvalidParamValue")
  }

  // The failed candidate must not replace the previous preview runtime.
  last_good.process(ctx)
  @debug.assert_eq(last_good.left().get(0), 0.25)
}
