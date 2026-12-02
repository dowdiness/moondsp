///|
/// PR-2 local enum used by A2/A3 closure-parameterized tests.
/// Mirrors the future VoicePoolError but lives in the test file because
/// VoicePoolError doesn't exist yet (added in PR 3). The pre-classifier
/// inside the test closure populates these variants by checking
/// max_voices and orphan_adsr_count before invoking the current
/// Option/Bool-returning API.
#derive(Eq, @debug.Debug)
enum A2Reason {
  InvalidMaxVoices
  OrphanAdsr
  CompileRejected
}

///|
/// PR-2 local enum mirroring the subset of VoicePoolError that the
/// VoicePool::set_template path can produce (no max_voices check there).
/// Deleted in PR 3 when the real VoicePoolError is available.
#derive(Eq, @debug.Debug)
enum A3Reason {
  OrphanAdsr
  CompileRejected
}

///|
/// PR-3 A2 closure: direct call to the raising VoicePool constructor, lifted to Result.
fn pr2_a2_closure(
  nodes : GraphDocument,
  ctx : DspContext,
  max_voices : Int32,
) -> Result[@voice.VoicePool, A2Reason] {
  (Ok(@voice.VoicePool(@graph.AnalyzedGraph::analyze(nodes), ctx, max_voices~)) catch {
    e => Err(e)
  }).map_err(fn(e) {
    match e {
      @voice.VoicePoolError::InvalidMaxVoices => A2Reason::InvalidMaxVoices
      @voice.VoicePoolError::OrphanAdsr => A2Reason::OrphanAdsr
      @voice.VoicePoolError::CompileRejected => A2Reason::CompileRejected
    }
  })
}

///|
/// PR-3 A3 closure: direct call to the new Result-returning VoicePool::set_template.
fn pr2_a3_closure(
  pool : @voice.VoicePool,
  nodes : GraphDocument,
) -> Result[Unit, A3Reason] {
  match
    @voice.VoicePool::set_template(pool, @graph.AnalyzedGraph::analyze(nodes)) {
    Ok(_) => Ok(())
    Err(@voice.VoicePoolError::OrphanAdsr) => Err(A3Reason::OrphanAdsr)
    Err(@voice.VoicePoolError::CompileRejected) =>
      Err(A3Reason::CompileRejected)
    // set_template doesn't accept max_voices, so InvalidMaxVoices must
    // never appear here. abort() catches a future regression where the
    // validation chain leaks an InvalidMaxVoices through, instead of
    // silently remapping it to CompileRejected and hiding the bug.
    Err(@voice.VoicePoolError::InvalidMaxVoices) =>
      abort("unexpected InvalidMaxVoices from VoicePool::set_template")
  }
}

///|
/// A2 well-formed: a minimal valid template (Oscillator → Output)
/// produces a VoicePool successfully. The `4` for `max_voices` is any
/// positive value — the rest of the A2 suite uses the same sentinel
/// when max_voices isn't under test (orphan, missing Output).
test "A2: well-formed template constructs VoicePool successfully" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a2_closure(nodes, ctx, 4)
  assert_true(result is Ok(_))
}

///|
/// A2 InvalidMaxVoices: max_voices=0 fails with the specific reason.
test "A2: max_voices=0 fails with InvalidMaxVoices" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a2_closure(nodes, ctx, 0)
  match result {
    Err(reason) => @debug.assert_eq(reason, A2Reason::InvalidMaxVoices)
    Ok(_) => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// A2 OrphanAdsr: a dead-code ADSR node (no consumer) fails with the
/// specific reason. Note: ADSR must be in the template but unreferenced
/// by Output, so optimize_graph eliminates it.
test "A2: orphan ADSR fails with OrphanAdsr" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a2_closure(nodes, ctx, 4)
  match result {
    Err(reason) => @debug.assert_eq(reason, A2Reason::OrphanAdsr)
    Ok(_) => fail("expected Err(OrphanAdsr), got Ok")
  }
}

///|
/// A2 CompileRejected: a template with no Output node fails with
/// CompileRejected.
test "A2: missing Output fails with CompileRejected" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let result = pr2_a2_closure(nodes, ctx, 4)
  match result {
    Err(reason) => @debug.assert_eq(reason, A2Reason::CompileRejected)
    Ok(_) => fail("expected Err(CompileRejected), got Ok")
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
  let pool = @voice.VoicePool(
    @graph.AnalyzedGraph::analyze(nodes),
    ctx,
    max_voices=4,
  )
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
  let pool = @voice.VoicePool(
    @graph.AnalyzedGraph::analyze(nodes),
    ctx,
    max_voices=4,
  )
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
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
  let pool = @voice.VoicePool(
    @graph.AnalyzedGraph::analyze(nodes),
    ctx,
    max_voices=4,
  )
  let new_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ])
  @debug.assert_eq(
    pr2_a3_closure(pool, new_nodes),
    Err(A3Reason::CompileRejected),
  )
}

///|
/// PR-2 A4 closure: passes through unchanged. BoundVoicePool already
/// returns Result[..., BoundVoicePoolError]. PR 3 changes only the
/// input type (Array → AnalyzedGraph).
fn pr2_a4_closure(
  nodes : GraphDocument,
  ctx : DspContext,
  builder : ControlBindingBuilder[@control.Control],
  max_voices : Int32,
) -> Result[@voice.BoundVoicePool, @voice.BoundVoicePoolError] {
  Ok(
    @voice.BoundVoicePool(
      AnalyzedGraph::analyze(nodes),
      ctx,
      builder,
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
  let builder = ControlBindingBuilder()
  let result = pr2_a4_closure(nodes, ctx, builder, 4)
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
  let builder = ControlBindingBuilder()
  let result = pr2_a4_closure(nodes, ctx, builder, 0)
  match result {
    Err(reason) =>
      @debug.assert_eq(reason, @voice.BoundVoicePoolError::InvalidMaxVoices)
    Ok(_) => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// A4 OrphanAdsr: dead-code ADSR fails with the specific variant.
test "A4: orphan ADSR fails with OrphanAdsr" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let builder = ControlBindingBuilder()
  let result = pr2_a4_closure(nodes, ctx, builder, 4)
  match result {
    Err(reason) =>
      @debug.assert_eq(reason, @voice.BoundVoicePoolError::OrphanAdsr)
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
  let builder = ControlBindingBuilder()
  let result = pr2_a4_closure(nodes, ctx, builder, 4)
  match result {
    Err(reason) =>
      @debug.assert_eq(reason, @voice.BoundVoicePoolError::CompileRejected)
    Ok(_) => fail("expected Err(CompileRejected), got Ok")
  }
}
