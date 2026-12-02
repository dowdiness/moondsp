///|
fn assert_facade_node_matches_model(
  label : String,
  node : DspNode,
  raw : @model.DspNode,
) -> Unit raise {
  guard node.body == @model.node_with_inputs(raw, input0=-1, input1=-1) else {
    fail("facade node constructor drift: \{label}")
  }
  guard node.kind() == dsp_node_kind_from_model(raw.kind()) else {
    fail("facade node kind drift: \{label}")
  }
  let (expected_input0, expected_input1) = match label {
    "oscillator_from"
    | "biquad"
    | "delay explicit"
    | "delay default"
    | "gain"
    | "clip"
    | "output"
    | "pan"
    | "stereo_mixdown" => (Some("src"), None)
    "envelope_gain" => (Some("src"), Some("env"))
    "mul" | "mix" => (Some("src"), Some("other"))
    _ => (None, None)
  }
  @debug.assert_eq(node.input0(), expected_input0)
  @debug.assert_eq(node.input1(), expected_input1)
  @debug.assert_eq(node.value0(), raw.value0())
  @debug.assert_eq(node.value1(), raw.value1())
  @debug.assert_eq(node.value2(), raw.value2())
  @debug.assert_eq(node.value3(), raw.value3())
  guard node.waveform() == raw.waveform() else {
    fail("facade node waveform drift: \{label}")
  }
  guard node.filter_mode() == raw.filter_mode() else {
    fail("facade node filter mode drift: \{label}")
  }
  @debug.assert_eq(node.max_delay(), raw.max_delay())
  @debug.assert_eq(node.delay_time(), raw.delay_time())
  @debug.assert_eq(node.seed(), raw.seed())
}

///|
fn assert_param_mapping(
  label : String,
  param : GraphParam,
  raw : @model.GraphParam,
) -> Unit raise {
  guard param.to_model() == raw else {
    fail("facade param to_model drift: \{label}")
  }
  guard graph_param_from_model(raw) == param else {
    fail("facade param from_model drift: \{label}")
  }
}

///|
fn assert_facade_control_matches_model(
  label : String,
  control : GraphControl,
  raw : @model.GraphControl,
) -> Unit raise {
  guard control.raw().kind() == raw.kind() else {
    fail("facade control raw kind drift: \{label}")
  }
  guard control.kind() == graph_control_kind_from_model(raw.kind()) else {
    fail("facade control kind drift: \{label}")
  }
  @debug.assert_eq(control.raw().node(), raw.node())
  @debug.assert_eq(control.node(), raw.node())
  guard control.raw().param() == raw.param() else {
    fail("facade control raw param drift: \{label}")
  }
  guard control.param().to_model() == raw.param() else {
    fail("facade control param drift: \{label}")
  }
  @debug.assert_eq(control.raw().value(), raw.value())
  @debug.assert_eq(control.value(), raw.value())
}

///|
fn parity_node_cases() -> Array[(String, DspNode, @model.DspNode)] {
  [
    ("constant", DspNode::constant(1.25), @model.DspNode::constant(1.25)),
    (
      "oscillator",
      DspNode::oscillator(Waveform::Saw, 440.0),
      @model.DspNode::oscillator(Waveform::Saw, 440.0),
    ),
    (
      "oscillator_from",
      DspNode::oscillator_from("src", Waveform::Square),
      @model.DspNode::oscillator_from(0, Waveform::Square),
    ),
    ("noise", DspNode::noise(99U), @model.DspNode::noise(99U)),
    (
      "adsr",
      DspNode::adsr(attack=0.001, decay=0.002, sustain=0.5, release=0.003),
      @model.DspNode::adsr(
        attack=0.001,
        decay=0.002,
        sustain=0.5,
        release=0.003,
      ),
    ),
    (
      "biquad",
      DspNode::biquad(
        input="src",
        mode=BiquadMode::HighPass,
        cutoff_hz=1200.0,
        q=0.75,
      ),
      @model.DspNode::biquad(
        input=0,
        mode=BiquadMode::HighPass,
        cutoff_hz=1200.0,
        q=0.75,
      ),
    ),
    (
      "delay explicit",
      DspNode::delay(input="src", max_delay=0.064, delay=0.012, feedback=0.25),
      @model.DspNode::delay(
        input=0,
        max_delay=0.064,
        delay=0.012,
        feedback=0.25,
      ),
    ),
    (
      "delay default",
      DspNode::delay(input="src", max_delay=0.064),
      @model.DspNode::delay(input=0, max_delay=0.064),
    ),
    ("gain", DspNode::gain("src", 0.5), @model.DspNode::gain(0, 0.5)),
    (
      "envelope_gain",
      DspNode::envelope_gain(input="src", envelope="env", amount=0.8),
      @model.DspNode::envelope_gain(input=0, envelope=1, amount=0.8),
    ),
    ("mul", DspNode::mul("src", "other"), @model.DspNode::mul(0, 1)),
    ("mix", DspNode::mix("src", "other"), @model.DspNode::mix(0, 1)),
    ("clip", DspNode::clip("src", 0.9), @model.DspNode::clip(0, 0.9)),
    ("output", DspNode::output("src"), @model.DspNode::output(0)),
    ("pan", DspNode::pan("src", -0.25), @model.DspNode::pan(0, -0.25)),
    (
      "stereo_mixdown",
      DspNode::stereo_mixdown("src"),
      @model.DspNode::stereo_mixdown(0),
    ),
  ]
}

///|
fn parity_node_kind_cases() -> Array[(@model.DspNodeKind, DspNodeKind)] {
  [
    (@model.DspNodeKind::Constant, DspNodeKind::Constant),
    (@model.DspNodeKind::Oscillator, DspNodeKind::Oscillator),
    (@model.DspNodeKind::Noise, DspNodeKind::Noise),
    (@model.DspNodeKind::Adsr, DspNodeKind::Adsr),
    (@model.DspNodeKind::Biquad, DspNodeKind::Biquad),
    (@model.DspNodeKind::Delay, DspNodeKind::Delay),
    (@model.DspNodeKind::Gain, DspNodeKind::Gain),
    (@model.DspNodeKind::Mul, DspNodeKind::Mul),
    (@model.DspNodeKind::Mix, DspNodeKind::Mix),
    (@model.DspNodeKind::Clip, DspNodeKind::Clip),
    (@model.DspNodeKind::Output, DspNodeKind::Output),
    (@model.DspNodeKind::Pan, DspNodeKind::Pan),
    (@model.DspNodeKind::StereoMixDown, DspNodeKind::StereoMixDown),
  ]
}

///|
fn parity_param_cases() -> Array[(String, GraphParam, @model.GraphParam)] {
  [
    ("Value", GraphParam::Value, @model.GraphParam::Value),
    ("Frequency", GraphParam::Frequency, @model.GraphParam::Frequency),
    ("Amount", GraphParam::Amount, @model.GraphParam::Amount),
    ("Position", GraphParam::Position, @model.GraphParam::Position),
    ("Threshold", GraphParam::Threshold, @model.GraphParam::Threshold),
    ("Cutoff", GraphParam::Cutoff, @model.GraphParam::Cutoff),
    ("Q", GraphParam::Q, @model.GraphParam::Q),
    ("Feedback", GraphParam::Feedback, @model.GraphParam::Feedback),
    ("DelayTime", GraphParam::DelayTime, @model.GraphParam::DelayTime),
    ("Attack", GraphParam::Attack, @model.GraphParam::Attack),
    ("Decay", GraphParam::Decay, @model.GraphParam::Decay),
    ("Sustain", GraphParam::Sustain, @model.GraphParam::Sustain),
    ("Release", GraphParam::Release, @model.GraphParam::Release),
    ("Number", GraphParam::Number, @model.GraphParam::Number),
    ("Pitch", GraphParam::Pitch, @model.GraphParam::Pitch),
    ("Speed", GraphParam::Speed, @model.GraphParam::Speed),
    ("Begin", GraphParam::Begin, @model.GraphParam::Begin),
    ("End", GraphParam::End, @model.GraphParam::End),
  ]
}

///|
fn parity_control_cases() -> Array[(String, GraphControl, @model.GraphControl)] {
  [
    (
      "gate_on",
      GraphControl::gate_on("env"),
      @model.GraphControl::gate_on("env"),
    ),
    (
      "gate_off",
      GraphControl::gate_off("env"),
      @model.GraphControl::gate_off("env"),
    ),
    (
      "set_param",
      GraphControl::set_param("osc", GraphParam::Frequency, 0.25),
      @model.GraphControl::set_param("osc", @model.GraphParam::Frequency, 0.25),
    ),
  ]
}

///|
test "graph facade constructors mirror internal model constructors" {
  for item in parity_node_cases() {
    let (label, node, raw) = item
    assert_facade_node_matches_model(label, node, raw)
  }
}

///|
test "graph facade enum conversions mirror internal model variants" {
  for item in parity_node_kind_cases() {
    let (raw, expected) = item
    assert_true(dsp_node_kind_from_model(raw) == expected)
  }
  for item in parity_param_cases() {
    let (label, param, raw) = item
    assert_param_mapping(label, param, raw)
  }
}

///|
test "graph facade controls mirror internal model controls" {
  for item in parity_control_cases() {
    let (label, control, raw) = item
    assert_facade_control_matches_model(label, control, raw)
  }
}

///|
test "graph facade node param and trait behavior delegates to internal model" {
  for item in parity_node_cases() {
    let (_, node, _) = item
    for param_item in parity_param_cases() {
      let (_, param, raw_param) = param_item
      @debug.assert_eq(
        node_accepts_param(node, param),
        @model.node_accepts_param(node.shape(), raw_param),
      )
    }
    @debug.assert_eq(
      NodeFoldable::is_foldable(node),
      @model.node_is_foldable(node.shape()),
    )
    @debug.assert_eq(
      NodeFoldable::fold_value(node, 2.0, 3.0),
      @model.node_fold_value(node.shape(), 2.0, 3.0),
    )
    @debug.assert_eq(
      NodeStateful::is_stateful(node),
      @model.node_is_stateful(node.shape()),
    )
    @debug.assert_eq(
      NodeEditable::can_insert_after(node),
      @model.node_can_insert_after(node.shape()),
    )
    @debug.assert_eq(
      NodeEditable::can_delete(node),
      @model.node_can_delete(node.shape()),
    )
  }
}
