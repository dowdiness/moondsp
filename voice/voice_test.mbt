///|
using @dsp {type AudioBuffer, type DspContext, type Waveform}

///|
using @graph {
  type Dsp,
  type AnalyzedGraph,
  type BoundTemplate,
  type ControlBinding,
  type DspNode,
  type GraphDocument,
  type GraphRejection,
  type GraphParam,
}

///|
fn assert_invalid_voice_handle(
  pool : @voice.VoicePool,
  result : @voice.VoiceControlError?,
  expected : @voice.VoiceHandle,
) -> Unit raise {
  assert_true(result is Some(@voice.VoiceControlError::InvalidVoiceHandle))
  match pool.last_rejection() {
    Some(@voice.VoiceRejection::InvalidVoiceHandle(handle)) =>
      assert_true(handle == expected)
    _ => assert_true(false)
  }
}

///|
/// `graph` with no control bindings.
fn unbound(graph : AnalyzedGraph) -> BoundTemplate[@control.Control] raise {
  BoundTemplate::of(graph, [])
}

///|
/// `graph` with `bindings`, and every envelope its output reaches gated by
/// `Gate`.
fn gated(
  graph : AnalyzedGraph,
  bindings : Array[ControlBinding[@control.Control]],
) -> BoundTemplate[@control.Control] raise {
  let all = bindings.copy()
  for node in graph.adsr_nodes() {
    all.push(ControlBinding::gate(key=@control.Control::Gate, node~))
  }
  BoundTemplate::of(graph, all)
}

///|
/// The voice frame, `Gain`, `Pan` and `Room` on gain, pan and send.
fn frame_bindings() -> Array[ControlBinding[@control.Control]] {
  [
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::Send.binding(@control.Control::Room),
  ]
}

///|
/// A pool of `graph` whose notes gate every envelope it reaches, with the
/// voice frame bound.
fn unbound_pool(
  graph : AnalyzedGraph,
  ctx : DspContext,
  max_voices~ : Int32 = 32,
) -> @voice.VoicePool raise @voice.VoicePoolError {
  @voice.VoicePool(try! gated(graph, frame_bindings()), ctx, max_voices~)
}

///|
/// Start a note on `pool`: its handle, or `None` when the pool rejects it.
fn[C : @control.ControlSource] start(
  pool : @voice.VoicePool,
  controls : C,
) -> @voice.VoiceHandle? {
  let start = @voice.NoteStart()
  match pool.note_on(controls, start) {
    None => Some(start.handle())
    Some(_) => None
  }
}

///|
/// `graph` with `Note` bound to the `Value` of node `node`.
fn note_on_value(
  graph : AnalyzedGraph,
  node : String,
) -> BoundTemplate[@control.Control] raise {
  BoundTemplate::of(graph, [
    ControlBinding::graph(key=@control.Control::Note, node~, param=Value),
  ])
}

///|
/// `controls` staged for the slots of `pool`; aborts on a key it does not
/// bind.
fn staged(
  pool : @voice.VoicePool,
  controls : Array[(@control.Control, Double)],
) -> @graph.ControlBatch[@control.Control] {
  let batch = @graph.ControlBatch(controls.length())
  for control in controls {
    batch.push(pool.slot(control.0).unwrap(), control.1)
  }
  batch
}

///|
test "is_voice_finished returns false during active envelope" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  let buf = AudioBuffer::filled(16)
  compiled.process(ctx, buf)
  assert_true(!compiled.is_voice_finished())
}

///|
test "is_voice_finished returns true after envelope completes release" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 100.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  let buf = AudioBuffer::filled(8)
  compiled.process(ctx, buf)
  ignore(compiled.set(Gate, 0.0))
  for i = 0; i < 10; i = i + 1 {
    compiled.process(ctx, buf)
  }
  assert_true(compiled.is_voice_finished())
}

///|
test "is_voice_finished returns true for graph with no ADSR when output is silent" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(0.0)),
    ("out", DspNode::output("level")),
  ])
  let compiled = Dsp::compile(unbound(AnalyzedGraph::analyze(nodes)), ctx)
  let buf = AudioBuffer::filled(4)
  compiled.process(ctx, buf)
  assert_true(compiled.is_voice_finished())
}

///|
test "is_voice_finished returns false when delay tail is audible" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("amp", DspNode::mul("osc", "env")),
    (
      "delay",
      DspNode::delay(
        input="amp",
        max_delay=0.1,
        delay=16.0 / 48000.0,
        feedback=0.9,
      ),
    ),
    ("out", DspNode::output("delay")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  let buf = AudioBuffer::filled(16)
  compiled.process(ctx, buf)
  ignore(compiled.set(Gate, 0.0))
  compiled.process(ctx, buf)
  assert_true(!compiled.is_voice_finished())
}

///|
test "voice pool constructor accepts valid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = Ok(unbound_pool(AnalyzedGraph::analyze(nodes), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
  assert_true(pool.unwrap().active_voice_count() == 0)
}

///|
test "voice pool constructor rejects invalid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([])
  let pool = Ok(unbound_pool(AnalyzedGraph::analyze(nodes), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Err(_))
}

///|
test "voice pool constructor rejects an envelope no gate binding names" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  // No note would open or close the envelope.
  let template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let pool = Ok(
    @voice.VoicePool(unbound(AnalyzedGraph::analyze(template)), ctx),
  ) catch {
    e => Err(e)
  }
  assert_true(pool is Err(@voice.VoicePoolError::UngatedEnvelope("env")))
}

///|
test "an envelope the output does not reach needs no gate" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("gain", DspNode::gain("osc", 1.0)),
    ("out", DspNode::output("gain")),
  ])
  let pool = @voice.VoicePool(unbound(AnalyzedGraph::analyze(template)), ctx)
  assert_true(start(pool, fixed([])) is Some(_))
}

///|
test "voice pool constructor accepts wired-ADSR template via envelope_gain" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = Ok(unbound_pool(AnalyzedGraph::analyze(template), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
}

///|
test "set_template rejects an envelope no gate binding names" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let wired_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(wired_template), ctx)
  let orphan_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  assert_true(
    try
      pool.set_template(unbound(AnalyzedGraph::analyze(orphan_template)))
    catch {
      _ => true
    } noraise {
      _ => false
    },
  )
}

///|
test "set_template rejection leaves previous template intact" {
  // Regression guard: a failed set_template must not partially mutate state.
  // note_on must still work against the original (wired) template after the
  // rejected attempt.
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let wired_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(wired_template), ctx)
  let orphan_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  assert_true(
    try
      pool.set_template(unbound(AnalyzedGraph::analyze(orphan_template)))
    catch {
      _ => true
    } noraise {
      _ => false
    },
  )
  // Pool should still be usable with the original template.
  assert_true(start(pool, fixed([])) is Some(_))
  assert_true(pool.active_voice_count() == 1)
}

///|
test "set_template accepts valid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx)
  let new_nodes = GraphDocument::of([
    ("level", DspNode::constant(880.0)),
    ("out", DspNode::output("level")),
  ])
  ignore(pool.set_template(unbound(AnalyzedGraph::analyze(new_nodes))))
}

///|
test "set_template rejects invalid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx)
  assert_true(
    try
      pool.set_template(unbound(AnalyzedGraph::analyze(GraphDocument::of([]))))
    catch {
      _ => true
    } noraise {
      _ => false
    },
  )
}

///|
test "voice pool constructor accepts valid empty bindings" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = Ok(
    @voice.VoicePool(BoundTemplate::of(AnalyzedGraph::analyze(nodes), []), ctx),
  ) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
}

///|
test "voice pool set_template rejection leaves prior bindings active" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes_a = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let nodes_b = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(
    BoundTemplate::of(AnalyzedGraph::analyze(nodes_a), [
      ControlBinding::graph(
        key=@control.Control::Note,
        node="osc",
        param=GraphParam::Frequency,
      ),
    ]),
    ctx,
  )
  let replacement = BoundTemplate::of(AnalyzedGraph::analyze(nodes_b), [])
  try pool.set_template(replacement) catch {
    @voice.VoicePoolError::UngatedEnvelope("env") => ()
    _ => assert_true(false)
  } noraise {
    _ => assert_true(false)
  }
  let controls : Map[@control.Control, Double] = Map([(Note, 880.0)])
  assert_true(start(pool, controls) is Some(_))
  assert_true(pool.active_voice_count() == 1)
}

///|
test "bound voice live control updates one active voice" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    note_on_value(AnalyzedGraph::analyze(nodes), "level"),
    ctx,
    max_voices=4,
  )
  let handle = start(pool, fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let before = before_left.get(0)
  match pool.apply_voice_control(handle, Note, 2.0) {
    None => ()
    Some(_) => assert_true(false)
  }
  let after_left = AudioBuffer::filled(4)
  let after_right = AudioBuffer::filled(4)
  pool.process(ctx, after_left, after_right)
  assert_true(after_left.get(0) > before * 1.5)
}

///|
test "bound voice live control rejects stale handles" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    note_on_value(AnalyzedGraph::analyze(nodes), "level"),
    ctx,
    max_voices=1,
  )
  let stale = start(pool, fixed([])).unwrap()
  let current = start(pool, fixed([])).unwrap()
  assert_invalid_voice_handle(
    pool,
    pool.apply_voice_control(stale, Note, 2.0),
    stale,
  )
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
}

///|
test "bound voice live control invalid batch leaves voice unchanged" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    note_on_value(AnalyzedGraph::analyze(nodes), "level"),
    ctx,
    max_voices=4,
  )
  let handle = start(pool, fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let before = before_left.get(0)
  assert_true(
    pool.apply_voice_controls(
      handle,
      staged(pool, [(Note, 2.0), (Note, 0.0 / 0.0)]),
    )
    is Some(@voice.VoiceControlError::Graph),
  )
  match pool.last_rejection() {
    Some(
      @voice.VoiceRejection::Graph(
        GraphRejection::InvalidParamValue(Note, _, _, _, ..),
      ),
    ) => ()
    _ => assert_true(false)
  }
  let after_left = AudioBuffer::filled(4)
  let after_right = AudioBuffer::filled(4)
  pool.process(ctx, after_left, after_right)
  assert_true((after_left.get(0) - before).abs() < 0.001)
}

///|
test "multi voice rejection preserves earlier targets and diagnostic order" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let template = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("source", DspNode::constant(1.0)),
      ("out", DspNode::output("source")),
    ]),
  )
  let pool = @voice.VoicePool(
    note_on_value(template, "source"),
    ctx,
    max_voices=3,
  )
  let first = start(pool, fixed([])).unwrap()
  let stale = start(pool, fixed([])).unwrap()
  assert_true(pool.kill(stale) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  let before = left.get(0)
  assert_invalid_voice_handle(
    pool,
    @voice.apply_controls_to_voices(
      [(pool, first), (pool, stale)],
      staged(pool, [(Note, 2.0)]),
    ),
    stale,
  )
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_eq(left.get(0), before)
  assert_true(
    @voice.apply_controls_to_voices(
      [(pool, first), (pool, stale)],
      staged(pool, [(Note, 0.0 / 0.0)]),
    )
    is Some(@voice.VoiceControlError::Graph),
  )
  match pool.last_rejection() {
    Some(
      @voice.VoiceRejection::Graph(
        GraphRejection::InvalidParamValue(Note, _, _, _, ..),
      ),
    ) => ()
    _ => fail("earlier graph rejection must precede later stale handle")
  }
  // The new template binds `Lpf`, which the first voice's does not.
  pool.set_template(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          ("source", DspNode::constant(1.0)),
          ("out", DspNode::output("source")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::Lpf,
          node="source",
          param=Value,
        ),
      ],
    ),
  )
  let second = start(pool, fixed([])).unwrap()
  assert_true(
    @voice.apply_controls_to_voices(
      [(pool, second), (pool, first)],
      staged(pool, [(Lpf, 2.0)]),
    )
    is Some(@voice.VoiceControlError::Graph),
  )
  match pool.last_rejection() {
    Some(@voice.VoiceRejection::Graph(GraphRejection::UnknownKey(Lpf, ..))) =>
      ()
    _ => fail("later voice must reject unsupported parameter")
  }
  assert_true(pool.kill(second) is None)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_eq(left.get(0), before)
}

///|
test "bound voice live control leaves future voice template unchanged" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    note_on_value(AnalyzedGraph::analyze(nodes), "level"),
    ctx,
    max_voices=4,
  )
  let first = start(pool, fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let template_output = before_left.get(0)
  match pool.apply_voice_control(first, Note, 2.0) {
    None => ()
    Some(_) => assert_true(false)
  }
  assert_true(pool.kill(first) is None)
  let future = start(pool, fixed([])).unwrap()
  let future_left = AudioBuffer::filled(4)
  let future_right = AudioBuffer::filled(4)
  pool.process(ctx, future_left, future_right)
  assert_true(pool.voice_state(future) is @voice.VoiceState::Active)
  assert_true((future_left.get(0) - template_output).abs() < 0.001)
}

///|
test "bound voice note_on controls leave later notes at template defaults" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    note_on_value(AnalyzedGraph::analyze(nodes), "level"),
    ctx,
    max_voices=1,
  )
  let raised = start(pool, fixed([(Note, 2.0)])).unwrap()
  let raised_left = AudioBuffer::filled(4)
  let raised_right = AudioBuffer::filled(4)
  pool.process(ctx, raised_left, raised_right)
  assert_true(pool.kill(raised) is None)
  let defaulted = start(pool, fixed([])).unwrap()
  let default_left = AudioBuffer::filled(4)
  let default_right = AudioBuffer::filled(4)
  pool.process(ctx, default_left, default_right)
  assert_true(pool.voice_state(defaulted) is @voice.VoiceState::Active)
  assert_true(raised_left.get(0) > default_left.get(0) * 1.5)
  assert_true(default_left.get(0) > 0.0)
}

///|
test "note_on allocates a voice and returns valid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([]))
  assert_true(handle is Some(_))
  assert_true(pool.active_voice_count() == 1)
}

///|
test "note_on fills pool to capacity" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  for i = 0; i < 4; i = i + 1 {
    let h = start(pool, fixed([]))
    assert_true(h is Some(_))
  }
  assert_true(pool.active_voice_count() == 4)
}

///|
test "note_on steals oldest active when pool is full" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  let h3 = start(pool, fixed([])).unwrap()
  // h1's slot was stolen
  assert_true(h3.slot() == h1.slot())
}

///|
test "note_off transitions voice to Releasing" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("out", DspNode::output("env")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  assert_true(pool.note_off(handle) is None)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}

///|
test "stale handle note_off returns error" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_true(pool.note_off(h1) is Some(_))
}

///|
test "stale handle note_off reports invalid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_invalid_voice_handle(pool, pool.note_off(h1), h1)
}

///|
test "stale handle voice_state returns Idle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_true(pool.voice_state(h1) is @voice.VoiceState::Idle)
}

///|
test "stale handle frame write returns error" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_true(pool.apply_voice_control(h1, Pan, 0.5) is Some(_))
}

///|
test "stale handle frame write reports invalid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_invalid_voice_handle(pool, pool.apply_voice_control(h1, Pan, 0.5), h1)
}

///|
test "drum template sd: noise envelope decays to silence via envelope_gain" {
  // Exact sd_template from browser_scheduler: noise → biquad → adsr → envelope_gain → output
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("noise", DspNode::noise(12345U)),
    (
      "filter",
      DspNode::biquad(
        input="noise",
        mode=@dsp.BiquadMode::BandPass,
        cutoff_hz=800.0,
        q=2.0,
      ),
    ),
    ("env", DspNode::adsr(attack=0.001, decay=0.08, sustain=0.0, release=0.05)),
    ("amp", DspNode::envelope_gain(input="filter", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  // First block: should have non-zero output (attack/decay phase)
  let left1 = AudioBuffer::filled(128)
  let right1 = AudioBuffer::filled(128)
  pool.process(ctx, left1, right1)
  let has_nonzero = for i in 0..<128 {
    if left1.get(i).abs() > 0.001 {
      break true
    }
  } nobreak {
    false
  }
  assert_true(has_nonzero)
  // After note_off + several blocks, output should decay to silence
  assert_true(pool.note_off(handle) is None)
  for j = 0; j < 50; j = j + 1 {
    let left = AudioBuffer::filled(128)
    let right = AudioBuffer::filled(128)
    pool.process(ctx, left, right)
  }
  // Voice should be reclaimed (Idle) — envelope finished
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
}

///|
test "process produces stereo output from mono voices" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(start(pool, fixed([])))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_true(left.get(i) > 0.0)
    assert_true(right.get(i) > 0.0)
    assert_true((left.get(i) - right.get(i)).abs() < 0.0001)
  }
}

///|
test "process pans hard left" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.apply_voice_control(handle, Pan, -1.0) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_true(left.get(i) > 0.9)
    assert_true(right.get(i).abs() < 0.0001)
  }
}

///|
test "a pan write pans hard right" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.apply_voice_control(handle, Pan, 1.0) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_true(left.get(i).abs() < 0.0001)
    assert_true(right.get(i) > 0.9)
  }
}

///|
test "shared send follows post-pan voice output and resets per note" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.apply_voice_control(handle, Pan, -1.0) is None)
  assert_true(pool.apply_voice_control(handle, Room, 0.5) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let send_left = AudioBuffer::filled(4)
  let send_right = AudioBuffer::filled(4)
  pool.process_with_send(ctx, left, right, send_left, send_right)
  for i in 0..<4 {
    assert_true((send_left.get(i) - left.get(i) * 0.5).abs() < 0.0001)
    assert_true(send_right.get(i).abs() < 0.0001)
  }
  pool.kill_all()
  ignore(start(pool, fixed([])))
  send_left.fill(0.0)
  send_right.fill(0.0)
  pool.process_with_send(ctx, left, right, send_left, send_right)
  for i in 0..<4 {
    assert_true(send_left.get(i).abs() < 0.0001)
    assert_true(send_right.get(i).abs() < 0.0001)
  }
}

///|
test "voice gain scales dry and send before pan; gain and pan reset per note" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.apply_voice_control(handle, Pan, -1.0) is None)
  assert_true(pool.apply_voice_control(handle, Room, 0.5) is None)
  assert_true(pool.apply_voice_control(handle, Gain, 0.25) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let send_left = AudioBuffer::filled(4)
  let send_right = AudioBuffer::filled(4)
  pool.process_with_send(ctx, left, right, send_left, send_right)
  for i in 0..<4 {
    // Hard-left pan of a constant 1.0 is 1.0 on the left.
    assert_true((left.get(i) - 0.25).abs() < 0.0001)
    assert_true((send_left.get(i) - 0.125).abs() < 0.0001)
  }
  pool.kill_all()
  // The next note on the same slot starts at unit gain and center pan.
  ignore(start(pool, fixed([])).unwrap())
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  let center = @dsp.pan_left_gain(0.0)
  for i in 0..<4 {
    assert_true((left.get(i) - center).abs() < 0.0001)
    assert_true((right.get(i) - center).abs() < 0.0001)
  }
  assert_true(pool.apply_voice_control(handle, Gain, 0.5) is Some(_))
}

///|
test "process reclaims finished releasing voices" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(0.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("out", DspNode::output("env")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  let left = AudioBuffer::filled(8)
  let right = AudioBuffer::filled(8)
  pool.process(ctx, left, right)
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.note_off(handle) is None)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_true(pool.active_voice_count() == 0)
}

///|
test "kill immediately idles an active voice" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.1)),
    ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(
    gated(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices=4,
  )
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.kill(handle) is None)
  assert_true(pool.active_voice_count() == 0)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
  assert_true(pool.kill(handle) is Some(_))
}

///|
test "kill reports the handle of an idle voice" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.1)),
    ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(
    gated(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices=4,
  )
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.kill(handle) is None)
  assert_true(pool.active_voice_count() == 0)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
  assert_invalid_voice_handle(pool, pool.kill(handle), handle)
}

///|
test "bound note_off reports stale handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    BoundTemplate::of(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices=1,
  )
  let stale = start(pool, fixed([])).unwrap()
  let current = start(pool, fixed([])).unwrap()
  assert_invalid_voice_handle(pool, pool.note_off(stale), stale)
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
  assert_true(pool.note_off(stale) is Some(_))
}

///|
test "a voice whose template binds no pan refuses a pan and stays centred" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    BoundTemplate::of(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices=4,
  )
  let handle = start(pool, fixed([])).unwrap()
  assert_true(pool.apply_voice_control(handle, Pan, -1.0) is Some(Graph))
  assert_true(pool.last_rejection() is Some(Graph(UnknownKey(Pan, entry=None))))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_eq(left.get(i), @dsp.pan_left_gain(0.0))
    assert_eq(right.get(i), @dsp.pan_right_gain(0.0))
  }
}

///|
test "a frame write to a stolen voice reports its stale handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(
    BoundTemplate::of(AnalyzedGraph::analyze(nodes), []),
    ctx,
    max_voices=1,
  )
  let stale = start(pool, fixed([])).unwrap()
  ignore(start(pool, fixed([])))
  assert_invalid_voice_handle(
    pool,
    pool.apply_voice_control(stale, Pan, 0.5),
    stale,
  )
  assert_true(pool.apply_voice_control(stale, Pan, 0.5) is Some(_))
}

///|
test "process mixes multiple voices" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(start(pool, fixed([])))
  ignore(start(pool, fixed([])))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  let one_voice_left = AudioBuffer::filled(4)
  let one_voice_right = AudioBuffer::filled(4)
  let pool2 = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(start(pool2, fixed([])))
  pool2.process(ctx, one_voice_left, one_voice_right)
  for i = 0; i < 4; i = i + 1 {
    assert_true((left.get(i) - 2.0 * one_voice_left.get(i)).abs() < 0.001)
  }
}

///|
test "new voices use updated template after set_template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes_a = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let nodes_b = GraphDocument::of([
    ("level", DspNode::constant(2.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes_a), ctx, max_voices=4)
  let _h1 = start(pool, fixed([])).unwrap()
  let left1 = AudioBuffer::filled(4)
  let right1 = AudioBuffer::filled(4)
  pool.process(ctx, left1, right1)
  let first_output = left1.get(0)
  ignore(pool.set_template(unbound(AnalyzedGraph::analyze(nodes_b))))
  let _h2 = start(pool, fixed([])).unwrap()
  let left2 = AudioBuffer::filled(4)
  let right2 = AudioBuffer::filled(4)
  pool.process(ctx, left2, right2)
  assert_true(left2.get(0) > first_output * 1.5)
}

///|
test "template replacement preserves the old voice; the next note plays the replacement's defaults" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let original = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(0.25)),
      ("out", DspNode::output("level")),
    ]),
  )
  let replacement = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(0.75)),
      ("out", DspNode::output("level")),
    ]),
  )
  let pool = unbound_pool(original, ctx, max_voices=1)
  let old_handle = start(pool, fixed([])).unwrap()
  let left = ctx.make_buffer()
  let right = ctx.make_buffer()
  pool.process(ctx, left, right)
  let old_sample = left.get(0)
  pool.set_template(unbound(replacement))
  assert_true(pool.voice_state(old_handle) is @voice.VoiceState::Active)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_true(left.all(sample => (sample - old_sample).abs() < 0.000000000001))
  let new_handle = start(pool, fixed([])).unwrap()
  assert_true(pool.voice_state(old_handle) is @voice.VoiceState::Idle)
  assert_true(pool.voice_state(new_handle) is @voice.VoiceState::Active)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_true(
    left.all(sample => (sample - old_sample * 3.0).abs() < 0.000000000001),
  )
}

///|
test "stealing prefers releasing over active" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.1)),
    ("out", DspNode::output("env")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  let h1 = start(pool, fixed([])).unwrap()
  let h2 = start(pool, fixed([])).unwrap()
  let left = AudioBuffer::filled(16)
  let right = AudioBuffer::filled(16)
  pool.process(ctx, left, right)
  assert_true(pool.note_off(h1) is None)
  assert_true(pool.voice_state(h1) is @voice.VoiceState::Releasing)
  assert_true(pool.voice_state(h2) is @voice.VoiceState::Active)
  let h3 = start(pool, fixed([])).unwrap()
  assert_true(h3.slot() == h1.slot())
}

///|
test "VoicePool process sanitizes final mixdown output" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  ignore(start(pool, fixed([])))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  // Clean constant output should have zero sanitized count
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  // Verify output is non-zero (voice was active)
  assert_true(left.get(0) > 0.0)
}

///|
/// B7: VoicePoolError::InvalidMaxVoices fires under max_voices <= 0.
test "B7: VoicePool constructor with max_voices=0 raises InvalidMaxVoices" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = AnalyzedGraph::analyze(nodes)
  try unbound_pool(template, ctx, max_voices=0) catch {
    e => @debug.assert_eq(e, @voice.VoicePoolError::InvalidMaxVoices)
  } noraise {
    _ => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// B7: VoicePoolError::UngatedEnvelope names an envelope no gate binds.
test "B7: VoicePool constructor with an ungated envelope raises UngatedEnvelope" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = unbound(AnalyzedGraph::analyze(nodes))
  try @voice.VoicePool(template, ctx, max_voices=4) catch {
    e => @debug.assert_eq(e, @voice.VoicePoolError::UngatedEnvelope("env"))
  } noraise {
    _ => fail("expected Err(UngatedEnvelope), got Ok")
  }
}

///|
/// B7: VoicePoolError::CompileRejected fires for missing Output.
test "B7: VoicePool constructor with missing Output raises CompileRejected" {
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = AnalyzedGraph::analyze(nodes)
  try unbound_pool(template, ctx, max_voices=4) catch {
    e => @debug.assert_eq(e, @voice.VoicePoolError::CompileRejected)
  } noraise {
    _ => fail("expected Err(CompileRejected), got Ok")
  }
}

///|
test "per-note envelope controls preserve older voices and reset on reuse" {
  let ctx = DspContext(sample_rate=SampleRate(128.0), block_size=128)
  let template = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(1.0)),
      ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  let bindings = BoundTemplate::of(template, [
    ControlBinding::graph(
      key=@control.Control::Attack,
      node="env",
      param=GraphParam::Attack,
    ),
    ControlBinding::graph(key=Decay, node="env", param=GraphParam::Decay),
    ControlBinding::graph(key=Sustain, node="env", param=GraphParam::Sustain),
    ControlBinding::graph(key=Release, node="env", param=GraphParam::Release),
    ControlBinding::gate(key=Gate, node="env"),
  ])
  let pool = @voice.VoicePool(bindings, ctx, max_voices=2)
  let left = ctx.make_buffer()
  let right = ctx.make_buffer()
  fn render_second() -> Unit {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
  }
  let old = start(pool, fixed([(Release, 2.0)])).unwrap()
  render_second()
  let peak = left.get(127)
  assert_true(peak > 0.0)
  assert_true(pool.note_off(old) is None)
  let newer = start(pool, fixed([(Attack, 2.0), (Sustain, 0.5)])).unwrap()
  render_second()
  // Old voice fades from 1 to .5 while new voice rises from 0 to .5.
  for i in 0..<128 {
    assert_true((left.get(i) - peak).abs() < 0.000001)
  }
  assert_true(pool.note_off(newer) is None)
  render_second()
  render_second()
  let reused = start(pool, fixed([])).unwrap()
  render_second()
  assert_true((left.get(0) - peak).abs() < 0.000001)
  assert_true(pool.note_off(reused) is None)
  render_second()
  assert_eq(left.get(0), 0.0)
  // A value outside the envelope's range rejects the note, and no voice
  // starts.
  let note = @voice.NoteStart()
  assert_true(
    pool.note_on(fixed([(Sustain, 2.0)]), note)
    is Some(@voice.VoiceControlError::Graph),
  )
  assert_true(
    pool.last_rejection()
    is Some(Graph(InvalidParamValue(Sustain, "env", Sustain, 2.0, ..))),
  )
  assert_eq(note.handle().slot(), -1)
  render_second()
  assert_eq(left.get(127), 0.0)
}

///|
test "instrument gate follows template changes without mutating note controls" {
  fn template(
    attack : Double,
  ) -> AnalyzedGraph raise @graph.GraphDocumentError {
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        ("env", DspNode::adsr(attack~, decay=0.1, sustain=0.5, release=0.1)),
        (
          "amp",
          DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
        ),
        ("out", DspNode::output("amp")),
      ]),
    )
  }
  fn bound(attack : Double) -> BoundTemplate[@control.Control] raise {
    BoundTemplate::of(template(attack), [
      ControlBinding::graph(
        key=@control.Control::Attack,
        node="env",
        param=GraphParam::Attack,
      ),
      ControlBinding::graph(key=Decay, node="env", param=GraphParam::Decay),
      ControlBinding::graph(key=Sustain, node="env", param=GraphParam::Sustain),
      ControlBinding::graph(key=Release, node="env", param=GraphParam::Release),
      ControlBinding::gate(key=Gate, node="env"),
    ])
  }
  let ctx = DspContext(sample_rate=SampleRate(128.0), block_size=128)
  let pool = @voice.VoicePool(bound(1.0), ctx)
  let controls : Map[@control.Control, Double] = Map([(Hold, 2.0)])
  assert_eq(gate_seconds(pool, controls), Some(3.0))
  assert_true(start(pool, controls) is Some(_))
  assert_eq(controls.length(), 1)
  assert_eq(controls.get(Hold), Some(2.0))
  assert_eq(gate_of(pool, fixed([])), Some(@voice.NoteGate::EventEnd))
  // `NaN` is no control value: a NaN hold is no hold, and the event gate applies.
  assert_eq(
    gate_of(pool, fixed([(Hold, 0.0 / 0.0)])),
    Some(@voice.NoteGate::EventEnd),
  )
  // A hold or a held attack outside its domain rejects the note, naming it.
  assert_eq(gate_of(pool, fixed([(Hold, -1.0)])), None)
  assert_true(pool.last_rejection() is Some(InvalidHeldValue(Hold, -1.0)))
  assert_eq(gate_of(pool, fixed([(Hold, 1.0), (Attack, 1.0e9)])), None)
  assert_true(pool.last_rejection() is Some(InvalidHeldValue(Attack, 1.0e9)))
  pool.set_template(bound(2.0))
  assert_eq(gate_seconds(pool, controls), Some(4.0))
  assert_true(
    try pool.set_template(BoundTemplate::of(template(0.0), [])) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
  assert_eq(gate_seconds(pool, controls), Some(4.0))
  pool.set_template(gated(template(0.0), []))
  assert_eq(gate_of(pool, controls), Some(@voice.NoteGate::EventEnd))
}

///|
test "a held note sustains at full level until its gate ends" {
  let template = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(1.0)),
      ("env", DspNode::adsr(attack=0.01, decay=0.01, sustain=0.5, release=0.1)),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  let bindings = BoundTemplate::of(template, [
    ControlBinding::graph(
      key=@control.Control::Attack,
      node="env",
      param=GraphParam::Attack,
    ),
    ControlBinding::graph(key=Decay, node="env", param=GraphParam::Decay),
    ControlBinding::graph(key=Sustain, node="env", param=GraphParam::Sustain),
    ControlBinding::graph(key=Release, node="env", param=GraphParam::Release),
    ControlBinding::gate(key=Gate, node="env"),
  ])
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=100)
  fn level(controls : Map[@control.Control, Double]) -> Double raise {
    let pool = @voice.VoicePool(bindings, ctx, max_voices=1)
    ignore(start(pool, controls).unwrap())
    let left = AudioBuffer::filled(100)
    let right = AudioBuffer::filled(100)
    for _ in 0..<3 {
      left.fill(0.0)
      right.fill(0.0)
      pool.process(ctx, left, right)
    }
    left.get(99)
  }
  let event = level(fixed([(Sustain, 0.25)]))
  let held = level(fixed([(Sustain, 0.25), (Hold, 1.0)]))
  // After attack and decay, an event-gated note sits at its sustain level.
  assert_true((held / event - 4.0).abs() < 0.000001)
}

///|
test "followed values reach a releasing voice and end with the voice's slot" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          ("level", DspNode::constant(1.0)),
          (
            "env",
            DspNode::adsr(
              attack=0.00001,
              decay=0.00001,
              sustain=1.0,
              release=1.0,
            ),
          ),
          (
            "amp",
            DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
          ),
          ("out", DspNode::output("amp")),
        ]),
      ),
      [
        @voice.VoiceParam::Gain.binding(@control.Control::Gain),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
    left.get(3)
  }
  // gain follows t = num / den (`GainRamp`).
  let first = start(pool, GainRamp::{ onset: 1.0, }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  assert_true(pool.note_off(first) is None)
  pool.update_follows(1L, 4L)
  let released = level()
  assert_true(pool.voice_state(first) is Releasing)
  // A quarter of the level, less the first samples of a 1 s release.
  assert_true((released / full - 0.25).abs() < 0.001)
  // Stealing the slot starts a voice without the old follower.
  ignore(start(pool, fixed([(Gain, 1.0)])).unwrap())
  for _ in 0..<100 {
    ignore(level())
  }
  pool.update_follows(1L, 2L)
  assert_true((level() / full - 1.0).abs() < 0.000001)
}

///|
fn fixed(
  pairs : Array[(@control.Control, Double)],
) -> Map[@control.Control, Double] {
  Map(pairs)
}

///|
/// Gain `onset` at the onset, then t = num / den while the note sounds.
struct GainRamp {
  onset : Double
}

///|
impl @control.ControlSource for GainRamp with fn value(self, key) {
  match key {
    Gain => @control.ControlValue::of(self.onset)
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for GainRamp with fn reader(_, key) {
  match key {
    Gain =>
      Some((num, den) => {
        @control.ControlValue::of(num.to_double() / den.to_double())
      })
    _ => None
  }
}

///|
/// The gate of a note of `controls` that `pool` starts, or `None` when it
/// rejects the note.
fn gate_of(
  pool : @voice.VoicePool,
  controls : Map[@control.Control, Double],
) -> @voice.NoteGate? {
  let note = @voice.NoteStart()
  match pool.note_on(controls, note) {
    None => Some(note.gate())
    Some(_) => None
  }
}

///|
/// The seconds a held note of `controls` gates for in `pool`, or `None`.
fn gate_seconds(
  pool : @voice.VoicePool,
  controls : Map[@control.Control, Double],
) -> Double? {
  let note = @voice.NoteStart()
  match pool.note_on(controls, note) {
    None if note.gate() is AfterSeconds => Some(note.seconds())
    _ => None
  }
}

///|
/// The first block a voice plays after replaying sample 0 of `store`, which
/// held `first` while an earlier voice played two blocks and now holds
/// `second`. `steal` starts the new note on the sounding slot; otherwise the
/// earlier voice is killed first, so its idle graph is reset and reused.
fn sample_voice_restart(
  steal~ : Bool,
) -> (Array[Double], Double, @dsp.SampleLimit?) raise {
  let first = FixedArray::makei(16, index => {
    Float::from_double(1.0 - index.to_double() / 16.0)
  })
  let second = FixedArray::makei(16, index => {
    Float::from_double(-(index + 1).to_double() / 16.0)
  })
  let store = @dsp.SampleStore(entries=1, max_length=16, capacity=32)
  assert_eq(store.register(0, first, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          ("out", DspNode::output("sampleplayer")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::SampleNumber,
          node="sampleplayer",
          param=GraphParam::Number,
        ),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let play = fixed([(SampleNumber, 0.0)])
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  // The pool mixes into its outputs, so each block starts from silence.
  let render = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
  }
  let earlier = start(pool, play).unwrap()
  render()
  // The pan law's gain on the left channel, from the first sample, 1.0.
  let gain = left.get(0)
  render()
  assert_eq(store.register(0, second, root_pitch=60.0), None)
  if !steal {
    assert_true(pool.kill(earlier) is None)
  }
  let later = start(pool, play).unwrap()
  render()
  assert_true(pool.voice_state(later) is @voice.VoiceState::Active)
  let expected = Array::makei(4, index => second[index].to_double() * gain)
  // No sounding voice plays `first` now, so a scan frees its memory for a
  // third waveform.
  store.begin_scan()
  pool.mark_samples()
  store.end_scan()
  let third = store.register(0, first, root_pitch=60.0)
  (Array::makei(4, index => left.get(index) - expected[index]), gain, third)
}

///|
test "a reused voice plays its sample from the start of the current waveform" {
  for steal in [false, true] {
    let (errors, gain, third) = sample_voice_restart(steal~)
    assert_true(gain > 0.5)
    assert_eq(third, None, msg="steal=\{steal}")
    for error in errors {
      assert_true(error.abs() < 1.0e-12)
    }
  }
}

///|
/// Begin, end, speed and gain all vary while the note sounds.
struct SliceRamp {}

///|
impl @control.ControlSource for SliceRamp with fn value(_, key) {
  match key {
    Begin => @control.ControlValue::of(0.25)
    End => @control.ControlValue::of(0.75)
    Speed | Gain => @control.ControlValue::of(1.0)
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for SliceRamp with fn reader(_, key) {
  match key {
    Begin | End | Speed | Gain =>
      Some((num, den) => {
        @control.ControlValue::of(num.to_double() / den.to_double())
      })
    _ => None
  }
}

///|
test "controls fixed at onset get no follower; speed and gain follow" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          ("out", DspNode::output("sampleplayer")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::Speed,
          node="sampleplayer",
          param=GraphParam::Speed,
        ),
        ControlBinding::graph(
          key=@control.Control::Begin,
          node="sampleplayer",
          param=GraphParam::Begin,
        ),
        ControlBinding::graph(
          key=@control.Control::End,
          node="sampleplayer",
          param=GraphParam::End,
        ),
        @voice.VoiceParam::Gain.binding(@control.Control::Gain),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let handle = start(pool, SliceRamp::{ }).unwrap()
  let followed = []
  while pool.followed_key(handle, followed.length()) is Some(key) {
    assert_true(pool.followed_reader(handle, followed.length()) is Some(_))
    followed.push(key)
  }
  assert_eq(followed, [@control.Control::Speed, Gain])
}

///|
test "a scan finds the sample of a releasing voice, and not of a finished one" {
  let waveform = FixedArray::make(4800, Float::from_double(0.5))
  let store = @dsp.SampleStore(entries=1, max_length=4800, capacity=9600)
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          (
            "env",
            DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001),
          ),
          (
            "amp",
            DspNode::envelope_gain(
              input="sampleplayer",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("out", DspNode::output("amp")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::SampleNumber,
          node="sampleplayer",
          param=GraphParam::Number,
        ),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=2,
  )
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let voice = start(pool, fixed([(SampleNumber, 0.0)])).unwrap()
  pool.process(ctx, left, right)
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
  let scan = () => {
    store.begin_scan()
    pool.mark_samples()
    store.end_scan()
  }
  // The sounding voice plays the first waveform, 4,796 samples from its end,
  // and keeps it through its release.
  assert_true(pool.note_off(voice) is None)
  pool.process(ctx, left, right)
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Releasing)
  scan()
  assert_eq(
    store.register(0, waveform, root_pitch=60.0),
    Some(@dsp.SampleLimit::Memory),
  )
  for _ in 0..<100 {
    pool.process(ctx, left, right)
  }
  // Idle, with a free slot beside it, the voice plays nothing.
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Idle)
  scan()
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
}

///|
test "one follower sets every target its key binds, each at its scale" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  // Two gains in series, both following Lpf: the second at twice the value.
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          ("level", DspNode::constant(1.0)),
          (
            "env",
            DspNode::adsr(
              attack=0.00001,
              decay=0.00001,
              sustain=1.0,
              release=1.0,
            ),
          ),
          (
            "amp",
            DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
          ),
          ("gain", DspNode::gain("amp", 1.0)),
          ("gain2", DspNode::gain("gain", 1.0)),
          ("out", DspNode::output("gain2")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::Lpf,
          node="gain",
          param=GraphParam::Amount,
        ),
        ControlBinding::graph(
          key=@control.Control::Lpf,
          node="gain2",
          param=GraphParam::Amount,
          scale=2.0,
        ),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=1,
  )
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(2))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
    left.get(3)
  }
  let handle = start(pool, LpfBus::{ }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  // One follower for the key, however many targets it binds.
  assert_eq(pool.followed_key(handle, 0), Some(@control.Control::Lpf))
  assert_true(pool.followed_key(handle, 1) is None)
  pool.update_follows(0L, 1L)
  // 0.25 × 0.5: only the first target would give 0.25, only the second 0.5.
  assert_true((level() / full - 0.125).abs() < 0.000001)
}

///|
/// No value at the onset, then Lpf 0.25 while the note sounds.
struct LpfBus {}

///|
impl @control.ControlSource for LpfBus with fn value(_, _) {
  @control.ControlValue::absent()
}

///|
impl @control.ControlSource for LpfBus with fn reader(_, key) {
  match key {
    Lpf => Some((_, _) => @control.ControlValue::of(0.25))
    _ => None
  }
}

///|
test "a pool gates only under Gate, and Gate binds only gates" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let graph = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(1.0)),
      ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  // Gating under any other key leaves the envelope ungated.
  for key in @control.Control::all() {
    guard !(key is Gate) else { continue }
    let template = BoundTemplate::of(graph, [
      ControlBinding::gate(key~, node="env"),
    ])
    try @voice.VoicePool(template, ctx, max_voices=1) catch {
      error => assert_eq(error, @voice.VoicePoolError::UngatedEnvelope("env"))
    } noraise {
      _ => fail("a gate under \{key} must leave the envelope ungated")
    }
  }
  // `Gate` binding anything else is refused, the envelope's gate included.
  let template = BoundTemplate::of(graph, [
    ControlBinding::gate(key=@control.Control::Gate, node="env"),
    ControlBinding::graph(key=Gate, node="level", param=Value),
  ])
  try @voice.VoicePool(template, ctx, max_voices=1) catch {
    GateKeyNotGate(target) =>
      assert_true(target is Graph(param, ..) && param.node() == "level")
    error => fail("expected GateKeyNotGate, got \{error}")
  } noraise {
    _ => fail("a Gate key bound to a parameter must be refused")
  }
  // No caller writes `Gate` to a sounding voice.
  let pool = @voice.VoicePool(gated(graph, []), ctx, max_voices=1)
  assert_eq(pool.slot(Gate), None)
  let handle = start(pool, fixed([])).unwrap()
  assert_true(
    pool.apply_voice_control(handle, Gate, 0.0)
    is Some(@voice.VoiceControlError::Graph),
  )
  assert_true(
    pool.last_rejection() is Some(Graph(UnknownKey(Gate, entry=None))),
  )
  assert_true(pool.voice_state(handle) is Active)
}
