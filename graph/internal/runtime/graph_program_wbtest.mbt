///|
/// Compile without optimization, keeping every authoring position. `names[i]`
/// names `nodes[i]`.
fn compile_raw(
  nodes : Array[DspNode[Int32]],
  names : FixedArray[String],
  context : DspContext,
  channels : Channels,
) -> CompiledGraph raise PatchCompileError {
  build_graph_program(nodes, names, context, channels~).instantiate()
}

///|
fn assert_same_audio(
  actual : AudioBuffer,
  expected : AudioBuffer,
) -> Unit raise {
  for i in 0..<actual.length() {
    assert_true((actual.get(i) - expected.get(i)).abs() < 0.000000000001)
  }
}

///|
test "program instances own parameters reset and oscillator history" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let program = build_graph_program(
    [
      DspNode::constant(440.0),
      DspNode::oscillator_from(0, @dsp.Waveform::Sine),
      DspNode::output(1),
    ],
    positional_names(3),
    context,
    channels=Mono,
  )
  let changed = program.instantiate()
  let untouched = program.instantiate()
  let reference = program.instantiate()
  changed.assign(
    { live: 0, name: "n0", param: GraphParam::Value, domain: Finite, },
    880.0,
  )
  changed.process(context)
  changed.reset_runtime_state()
  for _ in 0..<3 {
    changed.process(context)
    untouched.process(context)
    reference.process(context)
    assert_same_audio(changed.left(), reference.left())
    assert_same_audio(untouched.left(), reference.left())
  }
  let fresh = program.instantiate()
  changed.reset_runtime_state()
  changed.process(context)
  fresh.process(context)
  assert_same_audio(changed.left(), fresh.left())
}

///|
test "transferred mono histories are independent of the old graph" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let sources = [
    [DspNode::oscillator(@dsp.Waveform::Sine, 440.0), DspNode::output(0)],
    [DspNode::noise(42U), DspNode::output(0)],
    [
      DspNode::adsr(attack=0.02, decay=0.03, sustain=0.5, release=0.04),
      DspNode::output(0),
    ],
    [
      DspNode::noise(42U),
      DspNode::biquad(
        input=0,
        mode=@dsp.BiquadMode::LowPass,
        cutoff_hz=1000.0,
        q=0.7,
      ),
      DspNode::output(1),
    ],
    [
      DspNode::noise(42U),
      DspNode::delay(
        input=0,
        max_delay=512.0 / 48000.0,
        delay=200.0 / 48000.0,
        feedback=0.4,
      ),
      DspNode::output(1),
    ],
  ]
  for nodes in sources {
    let names = positional_names(nodes.length())
    let old = compile_raw(nodes, names, context, Mono)
    let next = compile_raw(nodes, names, context, Mono)
    let reference = compile_raw(nodes, names, context, Mono)
    if nodes[0].kind() is Adsr {
      old.gate(0, true)
      reference.gate(0, true)
    }
    for _ in 0..<3 {
      old.process(context)
      reference.process(context)
    }
    next.copy_compatible_runtime_state_from(old)
    for _ in 0..<4 {
      old.process(context)
      next.process(context)
      reference.process(context)
      assert_same_audio(next.left(), reference.left())
    }
  }
}

///|
test "transferred stereo filter and delay histories remain independent" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = [
    DspNode::noise(42U),
    DspNode::pan(0, -0.3),
    DspNode::biquad(
      input=1,
      mode=@dsp.BiquadMode::LowPass,
      cutoff_hz=1000.0,
      q=0.7,
    ),
    DspNode::delay(
      input=2,
      max_delay=512.0 / 48000.0,
      delay=200.0 / 48000.0,
      feedback=0.4,
    ),
    DspNode::output(3),
  ]
  let names = positional_names(nodes.length())
  let old = compile_raw(nodes, names, context, Stereo)
  let next = compile_raw(nodes, names, context, Stereo)
  let reference = compile_raw(nodes, names, context, Stereo)
  for _ in 0..<3 {
    old.process(context)
    reference.process(context)
  }
  next.copy_compatible_runtime_state_from(old)
  for _ in 0..<4 {
    old.process(context)
    next.process(context)
    reference.process(context)
    assert_same_audio(next.left(), reference.left())
    assert_same_audio(next.right(), reference.right())
  }
}

///|
fn positional_names(count : Int32) -> FixedArray[String] {
  FixedArray::makei(count, i => "n\{i}")
}

///|
test "state transfers to the node of the same name, wherever it sits" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let low = DspNode::oscillator(@dsp.Waveform::Saw, 220.0)
  let high = DspNode::oscillator(@dsp.Waveform::Saw, 330.0)
  let in_order = [low, high, DspNode::mix(0, 1), DspNode::output(2)]
  let in_order_names : FixedArray[String] = ["low", "high", "sum", "out"]
  // The same graph with its oscillators swapped: same kinds, other positions.
  let swapped = [high, low, DspNode::mix(1, 0), DspNode::output(2)]
  let swapped_names : FixedArray[String] = ["high", "low", "sum", "out"]
  let old = compile_raw(in_order, in_order_names, context, Mono)
  let reference = compile_raw(in_order, in_order_names, context, Mono)
  let next = compile_raw(swapped, swapped_names, context, Mono)
  for _ in 0..<5 {
    old.process(context)
    reference.process(context)
  }
  next.copy_compatible_runtime_state_from(old)
  next.process(context)
  reference.process(context)
  assert_same_audio(next.left(), reference.left())
}

///|
test "a graph compiled at block size 0 holds and renders no samples" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=0)
  let sources = [
    [DspNode::constant(0.5), DspNode::output(0)],
    [
      DspNode::noise(42U),
      DspNode::mix(0, 2),
      DspNode::delay(
        input=1,
        max_delay=512.0 / 48000.0,
        delay=200.0 / 48000.0,
        feedback=0.4,
      ),
      DspNode::output(2),
    ],
  ]
  for nodes in sources {
    let graph = compile_raw(
      nodes,
      positional_names(nodes.length()),
      context,
      Mono,
    )
    assert_true(graph.compiled_buffer_capacity() == 0)
    graph.process(context)
    assert_true(graph.left().length() == 0)
    assert_true(graph.rendered == 0)
  }
}

///|
test "a feedback edge out of the output names the input slot it closes" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let refusal = (nodes : Array[DspNode[Int32]]) => {
    try {
      ignore(
        compile_raw(nodes, positional_names(nodes.length()), context, Mono),
      )
      None
    } catch {
      error => Some(error)
    }
  }
  assert_true(
    refusal([DspNode::gain(1, 0.5), DspNode::output(0)])
    is Some(InvalidFeedbackEdge("n1", "n0", Input0)),
  )
  assert_true(
    refusal([DspNode::noise(42U), DspNode::mix(0, 2), DspNode::output(1)])
    is Some(InvalidFeedbackEdge("n2", "n1", Input1)),
  )
}

///|
/// A random graph of mono one- and two-input nodes reading any node, itself
/// included, so cycles closing either input are common; the last node is the
/// output.
fn RenderGen::cyclic_graph(self : RenderGen) -> Array[DspNode[Int32]] {
  let count = 2 + self.next(10)
  let any = () => self.next(count - 1)
  Array::makei(count, index => {
    guard index < count - 1 else { return DspNode::output(any()) }
    match self.next(6) {
      0 => DspNode::noise(42U)
      1 => DspNode::mix(any(), any())
      2 => DspNode::mul(any(), any())
      3 => DspNode::envelope_gain(input=any(), envelope=any(), amount=0.5)
      4 => DspNode::oscillator_from(any(), @dsp.Waveform::Sine, phase=any())
      _ =>
        DspNode::delay(
          input=any(),
          max_delay=64.0 / 48000.0,
          delay=8.0 / 48000.0,
          feedback=0.5,
        )
    }
  })
}

///|
/// The program of `nodes`, or `None` when compile refuses it.
fn cyclic_program(nodes : Array[DspNode[Int32]]) -> GraphProgram? {
  try {
    let context = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
    build_graph_program(nodes, positional_names(nodes.length()), context)
  } catch {
    _ => None
  } noraise {
    program => Some(program)
  }
}

///|
/// No two feedback edges of a compiled graph close the same input.
fn feedback_edges_close_each_input_once(seed : Int32) -> Bool {
  guard cyclic_program(RenderGen(seed).cyclic_graph()) is Some(program) else {
    return true
  }
  let edges = program.feedback_edges
  for i in 0..<edges.length() {
    for j in (i + 1)..<edges.length() {
      if edges[i].1 == edges[j].1 && edges[i].2 == edges[j].2 {
        return false
      }
    }
  }
  true
}

///|
test "prop: no two feedback edges of a compiled graph close the same input" {
  @qc.quick_check_fn(feedback_edges_close_each_input_once, max_success=3000)
  // The generated graphs compile with feedback into either input.
  let slots : Array[GraphTopologyInputSlot] = []
  for seed in 0..<300 {
    if cyclic_program(RenderGen(seed).cyclic_graph()) is Some(program) {
      for edge in program.feedback_edges {
        slots.push(edge.2)
      }
    }
  }
  assert_true(slots.contains(Input0) && slots.contains(Input1))
}
