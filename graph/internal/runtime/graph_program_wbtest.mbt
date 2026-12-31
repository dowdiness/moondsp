///|
/// Compile without optimization, keeping every authoring position. `names[i]`
/// names `nodes[i]`.
fn compile_raw(
  nodes : Array[DspNode[Int32]],
  context : DspContext,
  channels : Channels,
) -> CompiledGraph raise PatchCompileError {
  build_graph_program(nodes, context, is_set=_ => false, channels~).instantiate()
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
      DspNode::oscillator(0, @dsp.Waveform::Sine),
      DspNode::output(1),
    ],
    context,
    is_set=_ => false,
    channels=Mono,
  )
  let changed = program.instantiate()
  let untouched = program.instantiate()
  let reference = program.instantiate()
  changed.assign(
    { live: 0, node: 0, param: NodeParam::Value, domain: Finite, },
    880.0,
  )
  changed.process()
  changed.reset_runtime_state()
  for _ in 0..<3 {
    changed.process()
    untouched.process()
    reference.process()
    assert_same_audio(changed.left(), reference.left())
    assert_same_audio(untouched.left(), reference.left())
  }
  let fresh = program.instantiate()
  changed.reset_runtime_state()
  changed.process()
  fresh.process()
  assert_same_audio(changed.left(), fresh.left())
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
    let graph = compile_raw(nodes, context, Mono)
    assert_true(graph.compiled_buffer_capacity() == 0)
    graph.process()
    assert_true(graph.left().length() == 0)
    assert_false(graph.is_voice_finished())
  }
}

///|
test "a feedback edge out of the output names the input slot it closes" {
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let refusal = (nodes : Array[DspNode[Int32]]) => {
    try {
      ignore(compile_raw(nodes, context, Mono))
      None
    } catch {
      error => Some(error)
    }
  }
  assert_true(
    refusal([DspNode::gain(1, 0.5), DspNode::output(0)])
    is Some(InvalidFeedbackEdge(from=1, to=0, slot=Input0)),
  )
  assert_true(
    refusal([DspNode::noise(42U), DspNode::mix(0, 2), DspNode::output(1)])
    is Some(InvalidFeedbackEdge(from=2, to=1, slot=Input1)),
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
      2 => DspNode::calculate(any(), Multiply, any())
      3 => DspNode::envelope_gain(input=any(), envelope=any(), level=0.5)
      4 => DspNode::oscillator(any(), @dsp.Waveform::Sine, phase=any())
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
    build_graph_program(nodes, context, is_set=_ => false)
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
  let slots : Array[InputSlot] = []
  for seed in 0..<300 {
    if cyclic_program(RenderGen(seed).cyclic_graph()) is Some(program) {
      for edge in program.feedback_edges {
        slots.push(edge.2)
      }
    }
  }
  assert_true(slots.contains(Input0) && slots.contains(Input1))
}
