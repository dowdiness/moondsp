///|
fn editor_preview_base_doc() -> @moondsp.Patch[Unit] raise @moondsp.PatchError {
  @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("gain", @moondsp.Node::gain("osc", 0.3)),
    ("out", @moondsp.Node::output("gain")),
  ])
}

///|
test "editor preview handoff: stages topology replacement and parameter update" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let active_doc = editor_preview_base_doc()
  let preview = @moondsp.LivePatch(
    keyed(active_doc, [Param("gain", Gain)]),
    ctx,
    crossfade_samples=16,
  )

  let replacement_doc = active_doc.edit([
    @moondsp.PatchEdit::Add("clip", @moondsp.Node::clip("gain", 0.75)),
    @moondsp.PatchEdit::Replace("out", @moondsp.Node::output("clip")),
  ])
  let replacement_template = keyed(replacement_doc, [Param("gain", Gain)])
  @debug.assert_eq(replacement_template.bindings().length(), 1)

  preview.swap(replacement_template)

  // Parameter-only UI edits address a bound key and are applied as controls,
  // not as graph recompiles. Because a hot-swap is pending, the runtime
  // checks and applies this batch to both graphs transactionally.
  assert_true(preview.set(Param("gain", Gain), 0.2) is Applied)

  preview.process(ctx)
  assert_true(preview.left().all(fn(sample) { sample.is_finite() }))
}

///|
test "editor preview handoff: a refused edit names its reason" {
  let refused = try
    editor_preview_base_doc().edit([@moondsp.PatchEdit::Remove("missing")])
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
  let last_good = @moondsp.AudioPatch(
    keyed(
      @moondsp.Patch([
        ("constant", @moondsp.Node::constant(0.25)),
        ("out", @moondsp.Node::output("constant")),
      ]),
      [],
    ),
    ctx,
  )
  let candidate = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "lpf",
      @moondsp.Node::biquad(
        input="osc",
        mode=LowPass,
        cutoff_hz=30000.0,
        q=0.707,
      ),
    ),
    ("out", @moondsp.Node::output("lpf")),
  ])

  let template = keyed(candidate, [])
  match (Ok(@moondsp.AudioPatch(template, ctx)) catch { e => Err(e) }) {
    Err(@moondsp.PatchCompileError::InvalidParamValue(node, kind, param, value)) => {
      @debug.assert_eq(node, "lpf")
      @debug.assert_eq(kind, @moondsp.NodeKind::Biquad)
      @debug.assert_eq(param, @moondsp.NodeParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected invalid preview candidate to report InvalidParamValue")
  }

  // The failed candidate must not replace the previous preview runtime.
  last_good.process(ctx)
  @debug.assert_eq(last_good.left().get(0), 0.25)
}
