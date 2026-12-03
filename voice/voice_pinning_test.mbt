///|
/// PR-2 local enum mirroring the subset of VoicePoolError that the
/// BoundVoicePool::set_template path can produce (no max_voices check there).
#derive(Eq, @debug.Debug)
enum A3Reason {
  OrphanAdsr
  CompileRejected
}

///|
/// PR-3 A3 closure: direct call to the Result-returning BoundVoicePool::set_template.
fn pr2_a3_closure(
  pool : @voice.BoundVoicePool,
  nodes : GraphDocument,
) -> Result[Unit, A3Reason] {
  match pool.set_template(unbound(AnalyzedGraph::analyze(nodes))) {
    Ok(_) => Ok(())
    Err(@voice.VoicePoolError::OrphanAdsr) => Err(A3Reason::OrphanAdsr)
    Err(@voice.VoicePoolError::CompileRejected) =>
      Err(A3Reason::CompileRejected)
    // set_template doesn't accept max_voices, so InvalidMaxVoices must
    // never appear here. abort() catches a future regression where the
    // validation chain leaks an InvalidMaxVoices through, instead of
    // silently remapping it to CompileRejected and hiding the bug.
    Err(@voice.VoicePoolError::InvalidMaxVoices) =>
      abort("unexpected InvalidMaxVoices from BoundVoicePool::set_template")
  }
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
  @debug.assert_eq(pr2_a3_closure(pool, new_nodes), Ok(()))
}

///|
/// A3: replacing with an orphan-ADSR template fails with OrphanAdsr.
test "A3: orphan ADSR replacement fails with OrphanAdsr" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("out", DspNode::output("osc")),
  ])
  @debug.assert_eq(pr2_a3_closure(pool, new_nodes), Err(A3Reason::OrphanAdsr))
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
    Err(A3Reason::CompileRejected),
  )
}

///|
/// PR-2 A4 closure: passes the BoundVoicePool constructor's error through.
fn pr2_a4_closure(
  nodes : GraphDocument,
  ctx : DspContext,
  max_voices : Int32,
) -> Result[@voice.BoundVoicePool, @voice.VoicePoolError] {
  Ok(
    @voice.BoundVoicePool(
      BoundTemplate::of(AnalyzedGraph::analyze(nodes), []).unwrap(),
      ctx,
      max_voices~,
    ),
  ) catch {
    e => Err(e)
  }
}

///|
/// A4: well-formed template + valid bindings constructs BoundVoicePool.
test "A4: well-formed template constructs BoundVoicePool successfully" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 4)
  assert_true(result is Ok(_))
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
    Err(reason) =>
      @debug.assert_eq(reason, @voice.VoicePoolError::InvalidMaxVoices)
    Ok(_) => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// A4 OrphanAdsr: dead-code ADSR fails with the specific variant.
test "A4: orphan ADSR fails with OrphanAdsr" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a4_closure(nodes, ctx, 4)
  match result {
    Err(reason) => @debug.assert_eq(reason, @voice.VoicePoolError::OrphanAdsr)
    Ok(_) => fail("expected Err(OrphanAdsr), got Ok")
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
    Err(reason) =>
      @debug.assert_eq(reason, @voice.VoicePoolError::CompileRejected)
    Ok(_) => fail("expected Err(CompileRejected), got Ok")
  }
}
