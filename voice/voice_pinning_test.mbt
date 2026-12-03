///|
/// PR-2 local enum mirroring the subset of VoicePoolError that the
/// VoicePool::set_template path can produce (no max_voices check there).
#derive(Eq, @debug.Debug)
enum A3Reason {
  UngatedEnvelope(String)
  GateKeyNotGate
  CompileRejected
}

///|
/// PR-3 A3 closure: direct call to the raising VoicePool::set_template.
fn pr2_a3_closure(
  pool : @voice.VoicePool,
  nodes : GraphDocument,
) -> A3Reason? raise {
  let template = unbound(AnalyzedGraph::analyze(nodes))
  pool.set_template(template) catch {
    UngatedEnvelope(node) => return Some(A3Reason::UngatedEnvelope(node))
    GateKeyNotGate(_) => return Some(A3Reason::GateKeyNotGate)
    CompileRejected => return Some(A3Reason::CompileRejected)
    // set_template doesn't accept max_voices, so InvalidMaxVoices must
    // never appear here. abort() catches a future regression where the
    // validation chain leaks an InvalidMaxVoices through, instead of
    // silently remapping it to CompileRejected and hiding the bug.
    InvalidMaxVoices =>
      abort("unexpected InvalidMaxVoices from VoicePool::set_template")
  }
  None
}

///|
/// A3: replacing with a well-formed template succeeds.
test "A3: well-formed replacement succeeds" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Square, 880.0)),
    ("out", DspNode::output("osc")),
  ])
  @debug.assert_eq(pr2_a3_closure(pool, new_nodes), None)
}

///|
/// A3: replacing with an ungated envelope fails with UngatedEnvelope.
test "A3: ungated envelope replacement fails with UngatedEnvelope" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  @debug.assert_eq(
    pr2_a3_closure(pool, new_nodes),
    Some(A3Reason::UngatedEnvelope("env")),
  )
}

///|
/// A3: replacing with a no-Output template fails with CompileRejected.
test "A3: missing Output replacement fails with CompileRejected" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ])
  @debug.assert_eq(
    pr2_a3_closure(pool, new_nodes),
    Some(A3Reason::CompileRejected),
  )
}

///|
/// PR-2 A4 closure: the VoicePool constructor's error, or `None` when it
/// constructs the pool.
fn pr2_a4_closure(
  nodes : GraphDocument,
  ctx : DspContext,
  max_voices : Int32,
) -> @voice.VoicePoolError? raise {
  let template = BoundTemplate::of(AnalyzedGraph::analyze(nodes), [])
  ignore(@voice.VoicePool(template, ctx, max_voices~)) catch {
    e => return Some(e)
  }
  None
}

///|
/// A4: well-formed template + valid bindings constructs VoicePool.
test "A4: well-formed template constructs VoicePool successfully" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 4)
  assert_true(result is None)
}

///|
/// A4 InvalidMaxVoices: max_voices=0 fails with the specific variant.
test "A4: max_voices=0 fails with InvalidMaxVoices" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 0)
  match result {
    Some(reason) =>
      @debug.assert_eq(reason, @voice.VoicePoolError::InvalidMaxVoices)
    None => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// A4 UngatedEnvelope: an envelope no gate binds fails with the specific
/// variant.
test "A4: ungated envelope fails with UngatedEnvelope" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 4)
  match result {
    Some(reason) =>
      @debug.assert_eq(reason, @voice.VoicePoolError::UngatedEnvelope("env"))
    None => fail("expected Err(UngatedEnvelope), got Ok")
  }
}

///|
/// A4 CompileRejected: missing Output fails with the specific variant.
test "A4: missing Output fails with CompileRejected" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 4)
  match result {
    Some(reason) =>
      @debug.assert_eq(reason, @voice.VoicePoolError::CompileRejected)
    None => fail("expected Err(CompileRejected), got Ok")
  }
}
