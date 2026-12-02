///|
using @dsp {type AudioBuffer, type DspContext, type Waveform}

///|
using @graph {
  type Dsp,
  type AnalyzedGraph,
  type ControlBindingBuilder,
  type ControlBindingError,
  type DspNode,
  type GraphDocument,
  type GraphControl,
  type GraphControlError,
  type GraphParamSlot,
}

///|
fn assert_invalid_voice_handle(
  result : Result[Unit, @voice.VoiceControlError],
  expected : @voice.VoiceHandle,
) -> Unit raise {
  match result {
    Err(@voice.VoiceControlError::InvalidVoiceHandle(handle)) =>
      assert_true(handle == expected)
    _ => assert_true(false)
  }
}

///|
test "is_voice_finished returns false during active envelope" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(AnalyzedGraph::analyze(nodes), ctx).unwrap()
  ignore(compiled.gate_on("env"))
  let buf = AudioBuffer::filled(16)
  compiled.process(ctx, buf)
  assert_true(!compiled.is_voice_finished())
}

///|
test "is_voice_finished returns true after envelope completes release" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 100.0)),
    (
      "env",
      DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=1.0),
    ),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(AnalyzedGraph::analyze(nodes), ctx).unwrap()
  ignore(compiled.gate_on("env"))
  let buf = AudioBuffer::filled(8)
  compiled.process(ctx, buf)
  ignore(compiled.gate_off("env"))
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
  let compiled = Dsp::compile(AnalyzedGraph::analyze(nodes), ctx).unwrap()
  let buf = AudioBuffer::filled(4)
  compiled.process(ctx, buf)
  assert_true(compiled.is_voice_finished())
}

///|
test "is_voice_finished returns false when delay tail is audible" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=0.0),
    ),
    ("amp", DspNode::mul("osc", "env")),
    (
      "delay",
      DspNode::delay(
        input="amp",
        max_delay_samples=4800,
        delay_samples=16,
        feedback=0.9,
      ),
    ),
    ("out", DspNode::output("delay")),
  ])
  let compiled = Dsp::compile(AnalyzedGraph::analyze(nodes), ctx).unwrap()
  ignore(compiled.gate_on("env"))
  let buf = AudioBuffer::filled(16)
  compiled.process(ctx, buf)
  ignore(compiled.gate_off("env"))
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
  let pool = Ok(@voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
  assert_true(pool.unwrap().active_voice_count() == 0)
}

///|
test "voice pool constructor rejects invalid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([])
  let pool = Ok(@voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Err(_))
}

///|
test "voice pool constructor rejects template with orphan ADSR" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  // Without the orphan-ADSR guard, VoicePool::note_on would silently no-op
  // `gate_on("env")` and voices would play with a flat envelope.
  let template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("gain", DspNode::gain("osc", 1.0)),
    ("out", DspNode::output("gain")),
  ])
  let pool = Ok(@voice.VoicePool(AnalyzedGraph::analyze(template), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Err(_))
}

///|
test "voice pool constructor accepts wired-ADSR template via envelope_gain" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = Ok(@voice.VoicePool(AnalyzedGraph::analyze(template), ctx)) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
}

///|
test "set_template rejects template with orphan ADSR" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let wired_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(wired_template), ctx)
  let orphan_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("gain", DspNode::gain("osc", 1.0)),
    ("out", DspNode::output("gain")),
  ])
  assert_true(
    pool.set_template(AnalyzedGraph::analyze(orphan_template)) is Err(_),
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
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(wired_template), ctx)
  let orphan_template = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("gain", DspNode::gain("osc", 1.0)),
    ("out", DspNode::output("gain")),
  ])
  assert_true(
    pool.set_template(AnalyzedGraph::analyze(orphan_template)) is Err(_),
  )
  // Pool should still be usable with the original template.
  assert_true(pool.note_on([]) is Some(_))
  assert_true(pool.active_voice_count() == 1)
}

///|
test "set_template accepts valid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx)
  let new_nodes = GraphDocument::of([
    ("level", DspNode::constant(880.0)),
    ("out", DspNode::output("level")),
  ])
  assert_true(pool.set_template(AnalyzedGraph::analyze(new_nodes)) is Ok(_))
}

///|
test "set_template rejects invalid template" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx)
  assert_true(
    pool.set_template(AnalyzedGraph::analyze(GraphDocument::of([]))) is Err(_),
  )
}

///|
test "bound voice pool constructor accepts valid empty bindings" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = Ok(
    @voice.BoundVoicePool(
      AnalyzedGraph::analyze(nodes),
      ctx,
      ControlBindingBuilder(),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(pool is Ok(_))
}

///|
test "bound voice pool constructor reports invalid bindings" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let result = Ok(
    @voice.BoundVoicePool(
      AnalyzedGraph::analyze(nodes),
      ctx,
      ControlBindingBuilder().bind(
        key=@control.Control::Note,
        node="missing",
        slot=GraphParamSlot::Value0,
      ),
    ),
  ) catch {
    e => Err(e)
  }
  match result {
    Err(
      @voice.BoundVoicePoolError::Binding(
        ControlBindingError::UnknownNode("missing"),
      ),
    ) => ()
    _ => assert_true(false)
  }
}

///|
test "bound voice pool set_template rejection leaves prior bindings active" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes_a = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let nodes_b = GraphDocument::of([
    ("noise", DspNode::noise(1U)),
    ("out", DspNode::output("noise")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes_a),
    ctx,
    ControlBindingBuilder().bind(
      key=@control.Control::Note,
      node="osc",
      slot=GraphParamSlot::Value0,
    ),
  )
  let rejected = pool.set_template(
    AnalyzedGraph::analyze(nodes_b),
    ControlBindingBuilder().bind(
      key=@control.Control::Note,
      node="noise",
      slot=GraphParamSlot::Value0,
    ),
  )
  match rejected {
    Err(@voice.BoundVoicePoolError::Binding(_)) => ()
    _ => assert_true(false)
  }
  let controls : Map[@control.Control, Double] = Map([(Note, 880.0)])
  assert_true(pool.note_on(controls) is Some(_))
  assert_true(pool.active_voice_count() == 1)
}

///|
test "bound voice live control updates one active voice" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let before = before_left.get(0)
  match
    pool.apply_voice_control_result(
      handle,
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
    ) {
    Ok(_) => ()
    Err(_) => assert_true(false)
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let stale = pool.note_on(fixed([])).unwrap()
  let current = pool.note_on(fixed([])).unwrap()
  match
    pool.apply_voice_control_result(
      stale,
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
    ) {
    Err(@voice.VoiceControlError::InvalidVoiceHandle(handle)) =>
      assert_true(handle == stale)
    _ => assert_true(false)
  }
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
}

///|
test "bound voice live control invalid batch leaves voice unchanged" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let before = before_left.get(0)
  match
    pool.apply_voice_controls_result(handle, [
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
      GraphControl::set_param("missing", GraphParamSlot::Value0, 3.0),
    ]) {
    Err(
      @voice.VoiceControlError::Graph(GraphControlError::UnknownNode("missing")),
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
  let pool = @voice.BoundVoicePool(
    template,
    ctx,
    ControlBindingBuilder(),
    max_voices=3,
  )
  let first = pool.note_on(fixed([])).unwrap()
  let stale = pool.note_on(fixed([])).unwrap()
  pool.kill_result(stale).unwrap()
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  let before = left.get(0)
  assert_invalid_voice_handle(
    @voice.apply_controls_to_voices([(pool, first), (pool, stale)], [
      GraphControl::set_param("source", GraphParamSlot::Value0, 2.0),
    ]),
    stale,
  )
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_eq(left.get(0), before)
  match
    @voice.apply_controls_to_voices([(pool, first), (pool, stale)], [
      GraphControl::set_param("missing", GraphParamSlot::Value0, 2.0),
    ]) {
    Err(
      @voice.VoiceControlError::Graph(GraphControlError::UnknownNode("missing")),
    ) => ()
    _ => fail("earlier graph rejection must precede later stale handle")
  }
  pool
  .set_template(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("source", DspNode::noise(42U)),
        ("out", DspNode::output("source")),
      ]),
    ),
    ControlBindingBuilder(),
  )
  .unwrap()
  let second = pool.note_on(fixed([])).unwrap()
  match
    @voice.apply_controls_to_voices([(pool, first), (pool, second)], [
      GraphControl::set_param("source", GraphParamSlot::Value0, 2.0),
    ]) {
    Err(
      @voice.VoiceControlError::Graph(
        GraphControlError::InvalidSlotForNode(_, _, _),
      ),
    ) => ()
    _ => fail("later voice must reject unsupported parameter")
  }
  pool.kill_result(second).unwrap()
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let first = pool.note_on(fixed([])).unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  let template_output = before_left.get(0)
  match
    pool.apply_voice_control_result(
      first,
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
    ) {
    Ok(_) => ()
    Err(_) => assert_true(false)
  }
  assert_true(pool.kill_result(first) is Ok(_))
  let future = pool.note_on(fixed([])).unwrap()
  let future_left = AudioBuffer::filled(4)
  let future_right = AudioBuffer::filled(4)
  pool.process(ctx, future_left, future_right)
  assert_true(pool.voice_state(future) is @voice.VoiceState::Active)
  assert_true((future_left.get(0) - template_output).abs() < 0.001)
}

///|
test "bound voice graph-control note_on reuses template defaults" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let raised = pool
    .note_on_graph_controls([
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
    ])
    .unwrap()
  let raised_left = AudioBuffer::filled(4)
  let raised_right = AudioBuffer::filled(4)
  pool.process(ctx, raised_left, raised_right)
  assert_true(pool.kill_result(raised) is Ok(_))
  let defaulted = pool.note_on_graph_controls([]).unwrap()
  let default_left = AudioBuffer::filled(4)
  let default_right = AudioBuffer::filled(4)
  pool.process(ctx, default_left, default_right)
  assert_true(pool.voice_state(defaulted) is @voice.VoiceState::Active)
  assert_true(raised_left.get(0) > default_left.get(0) * 1.5)
  assert_true(default_left.get(0) > 0.0)
}

///|
test "bound voice graph-control invalid steal leaves active voice unchanged" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let current = pool
    .note_on_graph_controls([
      GraphControl::set_param("level", GraphParamSlot::Value0, 2.0),
    ])
    .unwrap()
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  assert_true(
    pool.note_on_graph_controls([
      GraphControl::set_param("missing", GraphParamSlot::Value0, 3.0),
    ])
    is None,
  )
  let after_left = AudioBuffer::filled(4)
  let after_right = AudioBuffer::filled(4)
  pool.process(ctx, after_left, after_right)
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
  assert_true((after_left.get(0) - before_left.get(0)).abs() < 0.001)
}

///|
test "params4 sets a voice's params; a target from an earlier template starts none" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  assert_true(pool.param_target("missing", GraphParamSlot::Value0) is None)
  let level = pool.param_target("level", GraphParamSlot::Value0).unwrap()
  let handle_id = pool.note_on_params4_id(
    level, 2.0, level, 2.0, level, 2.0, level, 2.0, 0.0,
  )
  assert_true(handle_id >= 0L)
  let current = @voice.VoiceHandle::from_parts(
    slot=@voice.VoiceHandle::packed_slot(handle_id),
    generation=@voice.VoiceHandle::packed_generation(handle_id),
  )
  let before_left = AudioBuffer::filled(4)
  let before_right = AudioBuffer::filled(4)
  pool.process(ctx, before_left, before_right)
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
  assert_true(before_left.get(0) > 1.0)
  pool
  .set_template(AnalyzedGraph::analyze(nodes), ControlBindingBuilder())
  .unwrap()
  let rejected = pool.note_on_params4_id(
    level, 3.0, level, 3.0, level, 3.0, level, 3.0, 0.0,
  )
  assert_true(rejected < 0L)
  let after_left = AudioBuffer::filled(4)
  let after_right = AudioBuffer::filled(4)
  pool.process(ctx, after_left, after_right)
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
  assert_true((after_left.get(0) - before_left.get(0)).abs() < 0.001)
}

///|
test "note_on allocates a voice and returns valid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([])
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  for i = 0; i < 4; i = i + 1 {
    let h = pool.note_on([])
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  let h3 = pool.note_on([]).unwrap()
  // h1's slot was stolen
  assert_true(h3.slot == h1.slot)
}

///|
test "note_off transitions voice to Releasing" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("out", DspNode::output("env")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  assert_true(pool.note_off_result(handle) is Ok(_))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}

///|
test "note_off_result transitions voice to Releasing" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("out", DspNode::output("env")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  assert_true(pool.note_off_result(handle) is Ok(_))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}

///|
test "stale handle note_off_result returns error" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  assert_true(pool.note_off_result(h1) is Err(_))
}

///|
test "stale handle note_off_result reports invalid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  assert_invalid_voice_handle(pool.note_off_result(h1), h1)
}

///|
test "stale handle voice_state returns Idle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  assert_true(pool.voice_state(h1) is @voice.VoiceState::Idle)
}

///|
test "stale handle set_voice_pan_result returns error" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  assert_true(pool.set_voice_pan_result(h1, 0.5) is Err(_))
}

///|
test "stale handle set_voice_pan_result reports invalid handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let h1 = pool.note_on([]).unwrap()
  ignore(pool.note_on([]))
  assert_invalid_voice_handle(pool.set_voice_pan_result(h1, 0.5), h1)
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
    (
      "env",
      DspNode::adsr(attack_ms=1.0, decay_ms=80.0, sustain=0.0, release_ms=50.0),
    ),
    ("amp", DspNode::envelope_gain(input="filter", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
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
  assert_true(pool.note_off_result(handle) is Ok(_))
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(pool.note_on([]))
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.set_voice_pan_result(handle, -1.0) is Ok(_))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_true(left.get(i) > 0.9)
    assert_true(right.get(i).abs() < 0.0001)
  }
}

///|
test "set_voice_pan_result pans hard right" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.set_voice_pan_result(handle, 1.0) is Ok(_))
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.set_voice_pan_result(handle, -1.0) is Ok(_))
  assert_true(pool.set_voice_send_result(handle, 0.5) is Ok(_))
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
  ignore(pool.note_on([]))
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
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=1)
  let handle = pool.note_on([]).unwrap()
  assert_true(pool.set_voice_pan_result(handle, -1.0) is Ok(_))
  assert_true(pool.set_voice_send_result(handle, 0.5) is Ok(_))
  assert_true(pool.set_voice_gain_result(handle, 0.25) is Ok(_))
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
  ignore(pool.note_on([]).unwrap())
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  let center = @dsp.pan_left_gain(0.0)
  for i in 0..<4 {
    assert_true((left.get(i) - center).abs() < 0.0001)
    assert_true((right.get(i) - center).abs() < 0.0001)
  }
  assert_true(pool.set_voice_gain_result(handle, 0.5) is Err(_))
}

///|
test "process reclaims finished releasing voices" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(0.0)),
    (
      "env",
      DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=0.0),
    ),
    ("out", DspNode::output("env")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  let left = AudioBuffer::filled(8)
  let right = AudioBuffer::filled(8)
  pool.process(ctx, left, right)
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.note_off_result(handle) is Ok(_))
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
    (
      "env",
      DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=100.0),
    ),
    ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.kill_result(handle) is Ok(_))
  assert_true(pool.active_voice_count() == 0)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
  assert_true(pool.kill_result(handle) is Err(_))
}

///|
test "kill_result immediately idles an active voice" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    (
      "env",
      DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=100.0),
    ),
    ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  assert_true(pool.active_voice_count() == 1)
  assert_true(pool.kill_result(handle) is Ok(_))
  assert_true(pool.active_voice_count() == 0)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
  assert_invalid_voice_handle(pool.kill_result(handle), handle)
}

///|
test "bound note_off_result transitions voice to Releasing" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=50.0),
    ),
    ("out", DspNode::output("env")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  assert_true(pool.note_off_result(handle) is Ok(_))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}

///|
test "bound note_off_result reports stale handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let stale = pool.note_on(fixed([])).unwrap()
  let current = pool.note_on(fixed([])).unwrap()
  assert_invalid_voice_handle(pool.note_off_result(stale), stale)
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
  assert_true(pool.note_off_result(stale) is Err(_))
}

///|
test "bound set_voice_pan_result pans hard left" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=4,
  )
  let handle = pool.note_on(fixed([])).unwrap()
  assert_true(pool.set_voice_pan_result(handle, -1.0) is Ok(_))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  for i = 0; i < 4; i = i + 1 {
    assert_true(left.get(i) > 0.9)
    assert_true(right.get(i).abs() < 0.0001)
  }
}

///|
test "bound set_voice_pan_result reports stale handle" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(440.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let stale = pool.note_on(fixed([])).unwrap()
  ignore(pool.note_on(fixed([])))
  assert_invalid_voice_handle(pool.set_voice_pan_result(stale, 0.5), stale)
  assert_true(pool.set_voice_pan_result(stale, 0.5) is Err(_))
}

///|
test "process mixes multiple voices" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(pool.note_on([]))
  ignore(pool.note_on([]))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  let one_voice_left = AudioBuffer::filled(4)
  let one_voice_right = AudioBuffer::filled(4)
  let pool2 = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  ignore(pool2.note_on([]))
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
  let pool = @voice.VoicePool(
    AnalyzedGraph::analyze(nodes_a),
    ctx,
    max_voices=4,
  )
  let _h1 = pool.note_on([]).unwrap()
  let left1 = AudioBuffer::filled(4)
  let right1 = AudioBuffer::filled(4)
  pool.process(ctx, left1, right1)
  let first_output = left1.get(0)
  assert_true(pool.set_template(AnalyzedGraph::analyze(nodes_b)) is Ok(_))
  let _h2 = pool.note_on([]).unwrap()
  let left2 = AudioBuffer::filled(4)
  let right2 = AudioBuffer::filled(4)
  pool.process(ctx, left2, right2)
  assert_true(left2.get(0) > first_output * 1.5)
}

///|
test "rejected note after template replacement preserves old voice and prepared defaults" {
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
  let pool = @voice.VoicePool(original, ctx, max_voices=1)
  let old_handle = pool.note_on([]).unwrap()
  let left = ctx.make_buffer()
  let right = ctx.make_buffer()
  pool.process(ctx, left, right)
  let old_sample = left.get(0)
  pool.set_template(replacement).unwrap()
  assert_true(
    pool.note_on([
      GraphControl::set_param("level", GraphParamSlot::Value0, 0.5),
      GraphControl::set_param("missing", GraphParamSlot::Value0, 0.0),
    ])
    is None,
  )
  assert_true(pool.voice_state(old_handle) is @voice.VoiceState::Active)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  assert_true(left.all(sample => (sample - old_sample).abs() < 0.000000000001))
  let new_handle = pool.note_on([]).unwrap()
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
    (
      "env",
      DspNode::adsr(attack_ms=5.0, decay_ms=5.0, sustain=0.5, release_ms=100.0),
    ),
    ("out", DspNode::output("env")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  let h1 = pool.note_on([]).unwrap()
  let h2 = pool.note_on([]).unwrap()
  let left = AudioBuffer::filled(16)
  let right = AudioBuffer::filled(16)
  pool.process(ctx, left, right)
  assert_true(pool.note_off_result(h1) is Ok(_))
  assert_true(pool.voice_state(h1) is @voice.VoiceState::Releasing)
  assert_true(pool.voice_state(h2) is @voice.VoiceState::Active)
  let h3 = pool.note_on([]).unwrap()
  assert_true(h3.slot == h1.slot)
}

///|
test "VoicePool process sanitizes final mixdown output" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let pool = @voice.VoicePool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  ignore(pool.note_on([]))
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
  try @voice.VoicePool(template, ctx, max_voices=0) catch {
    e => @debug.assert_eq(e, @voice.VoicePoolError::InvalidMaxVoices)
  } noraise {
    _ => fail("expected Err(InvalidMaxVoices), got Ok")
  }
}

///|
/// B7: VoicePoolError::OrphanAdsr fires for dead-code ADSR.
test "B7: VoicePool constructor with orphan ADSR raises OrphanAdsr" {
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
  let template = AnalyzedGraph::analyze(nodes)
  try @voice.VoicePool(template, ctx, max_voices=4) catch {
    e => @debug.assert_eq(e, @voice.VoicePoolError::OrphanAdsr)
  } noraise {
    _ => fail("expected Err(OrphanAdsr), got Ok")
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
  try @voice.VoicePool(template, ctx, max_voices=4) catch {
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
      (
        "env",
        DspNode::adsr(attack_ms=0.0, decay_ms=0.0, sustain=1.0, release_ms=0.0),
      ),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  let bindings = ControlBindingBuilder()
    .bind(key=@control.Control::Attack, node="env", slot=GraphParamSlot::Value0)
    .bind(key=Decay, node="env", slot=GraphParamSlot::Value1)
    .bind(key=Sustain, node="env", slot=GraphParamSlot::Value2)
    .bind(key=Release, node="env", slot=GraphParamSlot::Value3)
  let pool = @voice.BoundVoicePool(template, ctx, bindings, max_voices=2)
  let left = ctx.make_buffer()
  let right = ctx.make_buffer()
  fn render_second() -> Unit {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
  }
  let old = pool.note_on(fixed([(Release, 2000.0)])).unwrap()
  render_second()
  let peak = left.get(127)
  assert_true(peak > 0.0)
  pool.note_off_result(old).unwrap()
  let newer = pool.note_on(fixed([(Attack, 2000.0), (Sustain, 0.5)])).unwrap()
  render_second()
  // Old voice fades from 1 to .5 while new voice rises from 0 to .5.
  for i in 0..<128 {
    assert_true((left.get(i) - peak).abs() < 0.000001)
  }
  pool.note_off_result(newer).unwrap()
  render_second()
  render_second()
  let reused = pool.note_on(fixed([])).unwrap()
  render_second()
  assert_true((left.get(0) - peak).abs() < 0.000001)
  pool.note_off_result(reused).unwrap()
  render_second()
  assert_eq(left.get(0), 0.0)
  // A value outside the envelope's range takes the nearest one it accepts:
  // sustain 2 holds at full level.
  ignore(pool.note_on(fixed([(Sustain, 2.0)])).unwrap())
  render_second()
  assert_true((left.get(127) - peak).abs() < 0.000001)
}

///|
test "instrument gate follows template changes without mutating note controls" {
  fn template(
    attack_ms : Double,
  ) -> AnalyzedGraph raise @graph.GraphDocumentError {
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        (
          "env",
          DspNode::adsr(
            attack_ms~,
            decay_ms=100.0,
            sustain=0.5,
            release_ms=100.0,
          ),
        ),
        (
          "amp",
          DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
        ),
        ("out", DspNode::output("amp")),
      ]),
    )
  }
  fn bindings() -> ControlBindingBuilder[@control.Control] {
    ControlBindingBuilder()
    .bind(
      key=@control.Control::Attack,
      node="env",
      slot=GraphParamSlot::Value0,
      unit=SecondsToMs,
    )
    .bind(key=Decay, node="env", slot=GraphParamSlot::Value1)
    .bind(key=Sustain, node="env", slot=GraphParamSlot::Value2)
    .bind(
      key=Release,
      node="env",
      slot=GraphParamSlot::Value3,
      unit=SecondsToMs,
    )
  }
  let ctx = DspContext(sample_rate=SampleRate(128.0), block_size=128)
  let pool = @voice.BoundVoicePool(template(1000.0), ctx, bindings())
  let controls : Map[@control.Control, Double] = Map([(Hold, 2.0)])
  assert_eq(gate_seconds(pool.note_gate(controls)), Some(3.0))
  assert_true(pool.note_on(controls) is Some(_))
  assert_eq(controls.length(), 1)
  assert_eq(controls.get(Hold), Some(2.0))
  assert_eq(pool.note_gate(fixed([])), @voice.NoteGate::EventEnd)
  // `NaN` is no control value: a NaN hold is no hold, and the event gate applies.
  assert_eq(
    pool.note_gate(fixed([(Hold, 0.0 / 0.0)])),
    @voice.NoteGate::EventEnd,
  )
  // A hold outside its domain holds for the nearest duration it admits.
  assert_eq(gate_seconds(pool.note_gate(fixed([(Hold, -1.0)]))), Some(1.0))
  assert_true(pool.note_on(fixed([(Hold, -1.0)])) is Some(_))
  pool.set_template(template(2000.0), bindings()).unwrap()
  assert_eq(gate_seconds(pool.note_gate(controls)), Some(4.0))
  let invalid = ControlBindingBuilder().bind(
    key=@control.Control::Attack,
    node="missing",
    slot=GraphParamSlot::Value0,
  )
  assert_true(pool.set_template(template(0.0), invalid) is Err(_))
  assert_eq(gate_seconds(pool.note_gate(controls)), Some(4.0))
  pool.set_template(template(0.0), ControlBindingBuilder()).unwrap()
  assert_eq(pool.note_gate(controls), @voice.NoteGate::EventEnd)
}

///|
test "a held note sustains at full level until its gate ends" {
  let template = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(1.0)),
      (
        "env",
        DspNode::adsr(
          attack_ms=10.0,
          decay_ms=10.0,
          sustain=0.5,
          release_ms=100.0,
        ),
      ),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  let bindings = ControlBindingBuilder()
    .bind(
      key=@control.Control::Attack,
      node="env",
      slot=GraphParamSlot::Value0,
      unit=SecondsToMs,
    )
    .bind(key=Decay, node="env", slot=GraphParamSlot::Value1)
    .bind(key=Sustain, node="env", slot=GraphParamSlot::Value2)
    .bind(
      key=Release,
      node="env",
      slot=GraphParamSlot::Value3,
      unit=SecondsToMs,
    )
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=100)
  fn level(controls : Map[@control.Control, Double]) -> Double raise {
    let pool = @voice.BoundVoicePool(template, ctx, bindings, max_voices=1)
    ignore(pool.note_on(controls).unwrap())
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        (
          "env",
          DspNode::adsr(
            attack_ms=0.01,
            decay_ms=0.01,
            sustain=1.0,
            release_ms=1000.0,
          ),
        ),
        (
          "amp",
          DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
        ),
        ("out", DspNode::output("amp")),
      ]),
    ),
    ctx,
    ControlBindingBuilder().bind_voice(key=@control.Control::Gain, param=Gain),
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
  let first = pool.note_on(GainRamp::{ onset: 1.0, }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  pool.note_off_result(first).unwrap()
  pool.update_follows(1L, 4L)
  let released = level()
  assert_true(pool.voice_state(first) is Releasing)
  // A quarter of the level, less the first samples of a 1 s release.
  assert_true((released / full - 0.25).abs() < 0.001)
  // Stealing the slot starts a voice without the old follower.
  ignore(pool.note_on(fixed([(Gain, 1.0)])).unwrap())
  for _ in 0..<100 {
    ignore(level())
  }
  pool.update_follows(1L, 2L)
  assert_true((level() / full - 1.0).abs() < 0.000001)
}

///|
test "follow refuses a stale handle, an earlier template's follower, and a key the voice follows" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(1.0)),
    ("out", DspNode::output("level")),
  ])
  let bindings = ControlBindingBuilder().bind_voice(
    key=@control.Control::Gain,
    param=Gain,
  )
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(nodes),
    ctx,
    bindings,
    max_voices=1,
  )
  let half = (_ : Int64, _ : Int64) => @control.ControlValue::of(0.5)
  let quarter = (_ : Int64, _ : Int64) => @control.ControlValue::of(0.25)
  let stale = pool.follower(Gain, half).unwrap()
  assert_true(pool.follower(Lpf, half) is None)
  pool.set_template(AnalyzedGraph::analyze(nodes), bindings).unwrap()
  let handle = pool.note_on(fixed([])).unwrap()
  assert_eq(pool.follow(handle, stale), Some(StaleFollower))
  assert_eq(pool.follow(handle, pool.follower(Gain, half).unwrap()), None)
  assert_eq(
    pool.follow(handle, pool.follower(Gain, quarter).unwrap()),
    Some(KeyAlreadyFollowed),
  )
  assert_true(pool.followed_key(handle, 1) is None)
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, left, right)
  let unit = left.get(3)
  pool.update_follows(0L, 1L)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, left, right)
  // The first follower stays: half, not a quarter.
  assert_true((left.get(3) / unit - 0.5).abs() < 0.000001)
  pool.kill_all()
  assert_eq(
    pool.follow(handle, pool.follower(Gain, half).unwrap()),
    Some(InvalidVoiceHandle),
  )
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
fn gate_seconds(gate : @voice.NoteGate) -> Double? {
  match gate {
    AfterSeconds(gate) => Some(gate.seconds())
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        (
          "sampleplayer",
          DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
        ),
        ("out", DspNode::output("sampleplayer")),
      ]),
    ),
    ctx,
    ControlBindingBuilder(),
    max_voices=1,
  )
  let play = [
    GraphControl::set_param("sampleplayer", GraphParamSlot::Value0, 0.0),
  ]
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  // The pool mixes into its outputs, so each block starts from silence.
  let render = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
  }
  let earlier = pool.note_on_graph_controls(play).unwrap()
  render()
  // The pan law's gain on the left channel, from the first sample, 1.0.
  let gain = left.get(0)
  render()
  assert_eq(store.register(0, second, root_pitch=60.0), None)
  if !steal {
    assert_true(pool.kill_result(earlier) is Ok(_))
  }
  let later = pool.note_on_graph_controls(play).unwrap()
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        (
          "sampleplayer",
          DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
        ),
        ("out", DspNode::output("sampleplayer")),
      ]),
    ),
    ctx,
    ControlBindingBuilder()
    .bind(
      key=@control.Control::Speed,
      node="sampleplayer",
      slot=GraphParamSlot::Value2,
    )
    .bind(
      key=@control.Control::Begin,
      node="sampleplayer",
      slot=GraphParamSlot::Value3,
    )
    .bind(
      key=@control.Control::End,
      node="sampleplayer",
      slot=GraphParamSlot::Value4,
    )
    .bind_voice(key=@control.Control::Gain, param=Gain),
    max_voices=1,
  )
  let handle = pool.note_on(SliceRamp::{ }).unwrap()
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        (
          "sampleplayer",
          DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
        ),
        (
          "env",
          DspNode::adsr(
            attack_ms=0.0,
            decay_ms=0.0,
            sustain=1.0,
            release_ms=1.0,
          ),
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
    ctx,
    ControlBindingBuilder(),
    max_voices=2,
  )
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let voice = pool
    .note_on_graph_controls([
      GraphControl::set_param("sampleplayer", GraphParamSlot::Value0, 0.0),
    ])
    .unwrap()
  pool.process(ctx, left, right)
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
  let scan = () => {
    store.begin_scan()
    pool.mark_samples()
    store.end_scan()
  }
  // The sounding voice plays the first waveform, 4,796 samples from its end,
  // and keeps it through its release.
  pool.note_off_result(voice).unwrap()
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
  let pool = @voice.BoundVoicePool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        (
          "env",
          DspNode::adsr(
            attack_ms=0.01,
            decay_ms=0.01,
            sustain=1.0,
            release_ms=1000.0,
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
    ctx,
    ControlBindingBuilder()
    .bind(key=@control.Control::Lpf, node="gain", slot=GraphParamSlot::Value0)
    .bind(
      key=@control.Control::Lpf,
      node="gain2",
      slot=GraphParamSlot::Value0,
      scale=2.0,
    ),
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
  let handle = pool.note_on(fixed([])).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  let quarter = (_ : Int64, _ : Int64) => @control.ControlValue::of(0.25)
  assert_eq(pool.follow(handle, pool.follower(Lpf, quarter).unwrap()), None)
  // One follower for the key, however many targets it binds.
  assert_true(pool.followed_key(handle, 1) is None)
  pool.update_follows(0L, 1L)
  // 0.25 × 0.5: only the first target would give 0.25, only the second 0.5.
  assert_true((level() / full - 0.125).abs() < 0.000001)
}
