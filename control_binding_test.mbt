///|
/// 4-node template where index 1 (the second Oscillator) has no downstream
/// consumer and is eliminated by optimize_graph. Used by orphan-binding tests.
fn orphan_template() -> Array[@moondsp.DspNode] {
  [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0), // index 0 — live (feeds Output via gain)
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0), // index 1 — orphan
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(2),
  ]
}

///|
test "build: valid bindings produce Ok" {
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="gain", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  assert_true(result is Ok(_))
}

///|
test "build: invalid node index returns InvalidNodeIndex" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=5, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::InvalidNodeIndex(5)),
  )
}

///|
test "build: negative node index returns InvalidNodeIndex" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=-1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::InvalidNodeIndex(-1)),
  )
}

///|
test "build: invalid slot for node returns InvalidSlotForNode" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="x", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::InvalidSlotForNode(
        1,
        @moondsp.GraphParamSlot::Value0,
      ),
    ),
  )
}

///|
test "build: a key binding one parameter twice returns DuplicateGraphBinding, whatever its scale" {
  // Oscillator feeds gain feeds output — all nodes are live (osc is not
  // foldable, so constant-folding cannot eliminate it).
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="freq", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .bind(
      key="freq",
      node_index=0,
      slot=@moondsp.GraphParamSlot::Value0,
      scale=2.0,
    )
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::DuplicateGraphBinding(
        "freq",
        0,
        @moondsp.GraphParamSlot::Value0,
      ),
    ),
  )
}

///|
test "build: multiple keys mapping to same node and slot are allowed" {
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::output(0),
  ]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="note", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  assert_true(result is Ok(_))
}

///|
test "build: empty builder produces Ok with empty map" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let result = (
    @moondsp.ControlBindingBuilder() : @moondsp.ControlBindingBuilder[String]).build(
    @moondsp.AnalyzedGraph::analyze(template),
  )
  assert_true(result is Ok(_))
}

///|
test "resolve: all present keys converted in binding insertion order" {
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="gain", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = { "note": 60.0, "gain": 0.5 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 2)
  @debug.assert_eq(result[0].node_index(), 0)
  @debug.assert_eq(result[0].slot(), @moondsp.GraphParamSlot::Value0)
  @debug.assert_eq(result[0].value(), 60.0)
  @debug.assert_eq(result[1].node_index(), 1)
  @debug.assert_eq(result[1].slot(), @moondsp.GraphParamSlot::Value0)
  @debug.assert_eq(result[1].value(), 0.5)
}

///|
test "resolve: partial map skips missing keys" {
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="gain", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = { "gain": 0.8 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 1)
  @debug.assert_eq(result[0].node_index(), 1)
  @debug.assert_eq(result[0].value(), 0.8)
}

///|
test "resolve: extra keys in map are ignored" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = { "freq": 220.0, "unknown": 99.0 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 1)
  @debug.assert_eq(result[0].value(), 220.0)
}

///|
test "resolve: empty map produces empty controls" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = Map([])
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 0)
}

///|
test "resolve: empty binding map produces empty controls" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let map = @moondsp.ControlBindingBuilder()
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = { "freq": 440.0 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 0)
}

///|
test "integration: resolved controls accepted by VoicePool::note_on" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let pool = @moondsp.VoicePool(
    @moondsp.AnalyzedGraph::analyze(template),
    ctx,
    max_voices=4,
  )
  let bindings = @moondsp.ControlBindingBuilder()
    .bind(key="note", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="gain", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let controls : Map[String, Double] = { "note": 880.0, "gain": 0.5 }
  let resolved = bindings.resolve_controls(key => controls.get(key))
  let handle = pool.note_on(resolved)
  assert_true(handle is Some(_))
  assert_true(pool.voice_state(handle.unwrap()) is @moondsp.VoiceState::Active)
}

///|
test "build: post-build bind does not mutate validated map" {
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let builder = @moondsp.ControlBindingBuilder().bind(
    key="freq",
    node_index=0,
    slot=@moondsp.GraphParamSlot::Value0,
  )
  let map = builder.build(@moondsp.AnalyzedGraph::analyze(template)).unwrap()
  // Mutate the builder after build — must not affect the validated map
  ignore(
    builder.bind(
      key="extra",
      node_index=0,
      slot=@moondsp.GraphParamSlot::Value0,
    ),
  )
  @debug.assert_eq(map.length(), 1)
}

///|
test "build: live binding on surviving node produces Ok" {
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  assert_true(result is Ok(_))
}

///|
test "build: orphan binding returns OrphanBinding with key and index" {
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="orphan_freq", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::OrphanBinding("orphan_freq", 1)),
  )
}

///|
test "build: orphan error carries the specific binding's key" {
  // Two bindings on the same orphan node with different keys — build reports
  // the FIRST encountered (insertion order).
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="orphan_a", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="orphan_b", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::OrphanBinding("orphan_a", 1)),
  )
}

///|
test "build: slot error preempts orphan check" {
  // Node 1 is Output — has no Value0 slot. Slot check runs before orphan
  // check per the per-binding validation ordering.
  let template = [@moondsp.DspNode::constant(1.0), @moondsp.DspNode::output(0)]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="x", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::InvalidSlotForNode(
        1,
        @moondsp.GraphParamSlot::Value0,
      ),
    ),
  )
}

///|
test "build: bounds error preempts orphan check" {
  // Out-of-range node_index reports InvalidNodeIndex regardless of
  // optimization state.
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="x", node_index=99, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::InvalidNodeIndex(99)),
  )
}

///|
test "build: orphan preempts duplicate key" {
  // First binding is orphan; duplicate appears later. Orphan reported first.
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="dup", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="dup", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::OrphanBinding("dup", 1)),
  )
}

///|
test "build: duplicate graph binding still reported for live-node bindings" {
  // Regression: no orphans present, duplicate check still fires.
  let template = [
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="g", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="g", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::DuplicateGraphBinding(
        "g",
        1,
        @moondsp.GraphParamSlot::Value0,
      ),
    ),
  )
}

///|
test "build: a binding with several errors reports duplicate, scale, bounds, slot, then liveness" {
  let template = @moondsp.AnalyzedGraph::analyze(orphan_template())
  let first = @moondsp.ControlBinding::ControlBinding(
    key="k",
    target=Graph(node=0, slot=Value0, unit=Linear, scale=1.0),
  )
  // Each case has every error of the case after it, plus one more.
  let build = (target : @moondsp.ControlTarget) => {
    @moondsp.ControlBindingBuilder()
    .add(first)
    .add(@moondsp.ControlBinding::ControlBinding(key="k", target~))
    .build(template)
  }
  @debug.assert_eq(
    build(Graph(node=0, slot=Value0, unit=Linear, scale=0.0)),
    Err(@moondsp.ControlBindingError::DuplicateGraphBinding("k", 0, Value0)),
  )
  @debug.assert_eq(
    build(Graph(node=99, slot=Value0, unit=Linear, scale=0.0)),
    Err(@moondsp.ControlBindingError::InvalidScale("k")),
  )
  @debug.assert_eq(
    build(Graph(node=99, slot=Value0, unit=Linear, scale=1.0)),
    Err(@moondsp.ControlBindingError::InvalidNodeIndex(99)),
  )
  // Node 1 is an orphaned oscillator, which has no delay slot.
  @debug.assert_eq(
    build(Graph(node=1, slot=DelaySamples, unit=Linear, scale=1.0)),
    Err(@moondsp.ControlBindingError::InvalidSlotForNode(1, DelaySamples)),
  )
}

///|
test "build: empty builder still succeeds on any template" {
  let result = (
    @moondsp.ControlBindingBuilder() : @moondsp.ControlBindingBuilder[String]).build(
    @moondsp.AnalyzedGraph::analyze(orphan_template()),
  )
  assert_true(result is Ok(_))
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  let template = [
    @moondsp.DspNode::constant(1.0),
    @moondsp.DspNode::gain(0, 0.3),
    @moondsp.DspNode::output(1),
  ]
  let bindings = @moondsp.ControlBindingBuilder()
    .bind(key="base", node_index=0, slot=@moondsp.GraphParamSlot::Value0)
    .bind(key="gain", node_index=1, slot=@moondsp.GraphParamSlot::Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  @debug.assert_eq(bindings.length(), 2)
}

///|
test "binding defaults belong to each validated template" {
  let builder = @moondsp.ControlBindingBuilder().bind(
    key="note",
    node_index=0,
    slot=@moondsp.GraphParamSlot::Value0,
  )
  let original = builder
    .build(
      @moondsp.AnalyzedGraph::analyze([
        @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
        @moondsp.DspNode::output(0),
      ]),
    )
    .unwrap()
  let changed = builder
    .build(
      @moondsp.AnalyzedGraph::analyze([
        @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0),
        @moondsp.DspNode::output(0),
      ]),
    )
    .unwrap()
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and route voice-frame keys" {
  let map = @moondsp.ControlBindingBuilder()
    .bind(
      key="note",
      node_index=0,
      slot=@moondsp.GraphParamSlot::Value0,
      unit=MidiToHz,
    )
    .bind(
      key="attack",
      node_index=1,
      slot=@moondsp.GraphParamSlot::Value0,
      unit=SecondsToMs,
    )
    .bind_voice(key="pan", param=Pan)
    .build(
      @moondsp.AnalyzedGraph::analyze([
        @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
        @moondsp.DspNode::adsr(
          attack_ms=5.0,
          decay_ms=10.0,
          sustain=1.0,
          release_ms=50.0,
        ),
        @moondsp.DspNode::envelope_gain(input=0, envelope=1, amount=1.0),
        @moondsp.DspNode::output(2),
      ]),
    )
    .unwrap()
  let controls = { "note": 60.0, "attack": 0.25, "pan": -1.0 }
  let result = map.resolve_controls(key => controls.get(key))
  // Voice-frame keys never become graph controls.
  @debug.assert_eq(result.length(), 2)
  // 440 × 2^((60 − 69) / 12)
  assert_true((result[0].value() - 261.6255653006).abs() < 0.000001)
  @debug.assert_eq(result[1].value(), 250.0)
  // Defaults read back in score units: 440 Hz is MIDI 69, 5 ms is 0.005 s.
  assert_true((map.default_value("note").unwrap() - 69.0).abs() < 0.000000001)
  @debug.assert_eq(map.default_value("attack"), Some(0.005))
  @debug.assert_eq(map.default_value("pan"), Some(0.0))
  let voice = []
  let controls = { "note": 60.0, "pan": -1.0 }
  map.each_voice_value(key => controls.get(key), (param, value) => {
    voice.push((param, value))
  })
  @debug.assert_eq(voice, [(@moondsp.VoiceParam::Pan, -1.0)])
}

///|
test "one key drives several targets, each at its own scale" {
  // Two oscillators mixed: the second follows the first at a fifth (×1.5).
  let template = @moondsp.AnalyzedGraph::analyze([
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 220.0),
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::mix(0, 1),
    @moondsp.DspNode::output(2),
  ])
  let map = @moondsp.ControlBindingBuilder()
    .bind(
      key="note",
      node_index=0,
      slot=@moondsp.GraphParamSlot::Value0,
      unit=MidiToHz,
    )
    .bind(
      key="note",
      node_index=1,
      slot=@moondsp.GraphParamSlot::Value0,
      unit=MidiToHz,
      scale=1.5,
    )
    .bind_voice(key="note", param=Gain)
    .build(template)
    .unwrap()
  let controls = { "note": 69.0 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 2)
  @debug.assert_eq(result[0].node_index(), 0)
  @debug.assert_eq(result[0].value(), 440.0)
  @debug.assert_eq(result[1].node_index(), 1)
  @debug.assert_eq(result[1].value(), 660.0)
  let note = map.bindings("note").unwrap()
  @debug.assert_eq(note.length(), 3)
  @debug.assert_eq(
    note[1].target,
    Graph(node=1, slot=Value0, unit=MidiToHz, scale=1.5),
  )
  @debug.assert_eq(note[2].target, Voice(Gain))
  @debug.assert_eq(map.bindings("missing"), None)
  // The default reads back from the first binding: 220 Hz is MIDI 57.
  assert_true((map.default_value("note").unwrap() - 57.0).abs() < 0.000000001)
  // The key's voice-frame binding is a third target.
  let voice = []
  map.each_voice_value(key => controls.get(key), (param, value) => {
    voice.push((param, value))
  })
  @debug.assert_eq(voice, [(@moondsp.VoiceParam::Gain, 69.0)])
}

///|
test "a scale must be finite and non-zero, and divides the default" {
  let template = @moondsp.AnalyzedGraph::analyze([
    @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
    @moondsp.DspNode::output(0),
  ])
  let with_scale = (scale : Double) => {
    @moondsp.ControlBindingBuilder()
    .bind(
      key="freq",
      node_index=0,
      slot=@moondsp.GraphParamSlot::Value0,
      scale~,
    )
    .build(template)
  }
  for scale in [0.0, 0.0 / 0.0, 1.0 / 0.0] {
    @debug.assert_eq(
      with_scale(scale),
      Err(@moondsp.ControlBindingError::InvalidScale("freq")),
    )
  }
  // 440 Hz at scale 4 is 110 in score units; a negative scale is allowed.
  @debug.assert_eq(with_scale(4.0).unwrap().default_value("freq"), Some(110.0))
  @debug.assert_eq(
    with_scale(-2.0).unwrap().default_value("freq"),
    Some(-220.0),
  )
}
