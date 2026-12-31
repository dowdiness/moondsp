///|
priv struct RenderGen {
  mut state : UInt32
}

///|
fn RenderGen::RenderGen(seed : Int32) -> RenderGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn RenderGen::next(self : RenderGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn RenderGen::between(self : RenderGen, low : Double, high : Double) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
/// A finite value; often one whose sum or product overflows.
fn RenderGen::level(self : RenderGen) -> Double {
  match self.next(8) {
    0 => 0.0
    1 => self.between(-1.0, 1.0) * 1.0e200
    2 | 3 => {
      let sign = if self.next(2) == 0 { -1.0 } else { 1.0 }
      sign * self.between(0.5, 1.0) * 1.7976931348623157e308
    }
    _ => self.between(-1.0, 1.0)
  }
}

///|
/// An envelope stage of up to about 19 samples at 48 kHz, so stages change
/// inside a block.
fn RenderGen::stage_time(self : RenderGen) -> Double {
  self.between(0.0, 0.0004)
}

///|
/// A pan position, often an end or a signed zero.
fn RenderGen::pan_position(self : RenderGen) -> Double {
  match self.next(6) {
    0 => -1.0
    1 => 1.0
    2 => 0.0
    3 => -0.0
    _ => self.between(-1.0, 1.0)
  }
}

///|
fn RenderGen::param_value(
  self : RenderGen,
  domain : @model.ParamDomain,
) -> Double {
  match domain {
    Finite => self.level()
    FiniteSignal =>
      if self.next(4) == 0 {
        self.between(-1.0, 1.0) * 3.4e38
      } else {
        self.between(-1.0, 1.0)
      }
    PanPosition => self.pan_position()
    NonNegative | StageTime => self.stage_time()
    ShapeTime => self.shape_time()
    UnitInterval => self.between(0.0, 1.0)
    Positive => if self.next(6) == 0 { 3.4e38 } else { self.between(0.1, 4.0) }
    QFactor =>
      match self.next(6) {
        0 => 1000.0
        1 => 0.0001
        _ => self.between(0.1, 4.0)
      }
    SampleNumber => self.next(3).to_double()
    SliceFraction =>
      match self.next(4) {
        0 => 0.0
        1 => 1.0
        _ => self.between(0.0, 1.0)
      }
    Feedback => self.between(-0.99, 0.99)
    DelayTime(max) =>
      if self.next(3) == 0 {
        0.0
      } else {
        max * self.between(0.0, 1.0)
      }
  }
}

///|
fn RenderGen::waveform(self : RenderGen) -> @dsp.Waveform {
  match self.next(4) {
    0 => Sine
    1 => Saw
    2 => Square
    _ => Triangle
  }
}

///|
/// One in four goes on for ever.
fn RenderGen::shape_time(self : RenderGen) -> Double {
  if self.next(4) == 0 {
    @dsp.FOREVER
  } else {
    self.stage_time()
  }
}

///|
/// A node reading no input.
fn RenderGen::source(self : RenderGen) -> DspNode[Int32] {
  match self.next(6) {
    0 => DspNode::Constant(value=self.level())
    1 =>
      DspNode::Param(
        default=if self.next(3) == 0 {
          self.level()
        } else {
          self.between(20.0, 4000.0)
        },
      )
    2 => DspNode::Noise(seed=self.next(1000).reinterpret_as_uint())
    3 =>
      DspNode::SamplePlayer(
        number=self.next(2).to_double(),
        pitch=self.between(48.0, 72.0),
        speed=self.between(-2.0, 2.0),
        begin=self.between(0.0, 0.5),
        end=self.between(0.5, 1.0),
        loop_samples=0.0,
        pitch_mod=None,
      )
    4 =>
      Shape(
        attack=self.stage_time(),
        hold=self.shape_time(),
        decay=self.shape_time(),
        sustain=self.between(0.0, 1.0),
        release=self.shape_time(),
        ends_with_note=self.next(2) == 0,
      )
    _ =>
      DspNode::Adsr(
        attack=self.stage_time(),
        decay=self.stage_time(),
        sustain=self.between(0.0, 1.0),
        release=self.stage_time(),
      )
  }
}

///|
/// A random acyclic graph of every node kind and channel count whose nodes
/// all reach its output, and whether the output is stereo. Each node reads
/// only earlier nodes, half the time the latest, so long chains are common.
fn RenderGen::acyclic_graph(self : RenderGen) -> (Array[DspNode[Int32]], Bool) {
  let nodes : Array[DspNode[Int32]] = [self.source()]
  let stereo = [false]
  if nodes[0] is SamplePlayer(_) {
    stereo[0] = true
    nodes.push(DspNode::StereoMixDown(input=0))
    stereo.push(false)
  }
  for _ in 0..<self.next(12) {
    let monos = Array::makei(nodes.length(), i => i).filter(i => !stereo[i])
    let stereos = Array::makei(nodes.length(), i => i).filter(i => stereo[i])
    let latest = (candidates : Array[Int32]) => {
      if self.next(2) == 0 {
        candidates[candidates.length() - 1]
      } else {
        candidates[self.next(candidates.length())]
      }
    }
    let mono = () => latest(monos)
    let any = () => latest(Array::makei(nodes.length(), i => i))
    let (node, is_stereo) = match self.next(14) {
      0 =>
        (
          DspNode::Oscillator(
            input=mono(),
            waveform=self.waveform(),
            phase=None,
            feedback=None,
            pitch_mod=None,
          ),
          false,
        )
      1 | 2 => {
        let input = any()
        (
          DspNode::Filter(
            input~,
            mode=match self.next(3) {
              0 => LowPass
              1 => HighPass
              _ => BandPass
            },
            cutoff=mono(),
            q=if self.next(6) == 0 { 1000.0 } else { self.between(0.1, 4.0) },
          ),
          stereo[input],
        )
      }
      3 => {
        let input = any()
        let max_delay = (1 + self.next(24)).to_double() / 48000.0
        (
          DspNode::Delay(
            input~,
            max_delay~,
            feedback=self.between(-0.99, 0.99),
            delay_time=if self.next(3) == 0 {
              0.0
            } else {
              max_delay * self.between(0.0, 1.0)
            },
          ),
          stereo[input],
        )
      }
      4 | 5 => {
        let input = any()
        (
          DspNode::Gain(
            input~,
            amount=self.param_value(FiniteSignal),
            envelope=None,
          ),
          stereo[input],
        )
      }
      6 => {
        let input = any()
        (
          DspNode::Clip(
            input~,
            threshold=if self.next(6) == 0 {
              3.4e38
            } else {
              self.between(0.1, 1.5)
            },
          ),
          stereo[input],
        )
      }
      7 =>
        (
          DspNode::Gain(
            input=mono(),
            envelope=Some(mono()),
            amount=self.param_value(FiniteSignal),
          ),
          false,
        )
      8 =>
        (
          DspNode::Calculate(left=mono(), calculation=Multiply, right=mono()),
          false,
        )
      9 => (DspNode::Mix(left=mono(), right=mono()), false)
      10 => {
        let calculation : @dsp.Calculation = match self.next(3) {
          0 => Divide
          1 => Max
          _ => Min
        }
        (DspNode::Calculate(left=mono(), calculation~, right=mono()), false)
      }
      11 => (DspNode::Pan(input=mono(), position=self.pan_position()), true)
      12 if !stereos.is_empty() =>
        (
          DspNode::StereoMixDown(input=stereos[self.next(stereos.length())]),
          false,
        )
      _ => {
        let source = self.source()
        (source, source is SamplePlayer(_))
      }
    }
    nodes.push(node)
    stereo.push(is_stereo)
  }
  let out_stereo = stereo.contains(true) && self.next(2) == 0
  let heard = Array::makei(nodes.length(), i => i).filter(i => {
    stereo[i] == out_stereo
  })
  let out = if self.next(2) == 0 {
    heard[heard.length() - 1]
  } else {
    heard[self.next(heard.length())]
  }
  // Keep the nodes the output reads.
  let reached = Array::make(nodes.length(), false)
  let stack = [out]
  while stack.pop() is Some(index) {
    if !reached[index] {
      reached[index] = true
      stack.push_iter(nodes[index].inputs().iter())
    }
  }
  let position = Array::make(nodes.length(), -1)
  let kept : Array[DspNode[Int32]] = []
  for index, node in nodes {
    if reached[index] {
      position[index] = kept.length()
      kept.push(@model.map_node_inputs(node, input => position[input]))
    }
  }
  kept.push(DspNode::Output(input=position[out]))
  (kept, out_stereo)
}

///|
/// The same bits, or both NaN.
fn same_sample(x : Float, y : Float) -> Bool {
  x.reinterpret_as_uint() == y.reinterpret_as_uint() ||
  (x.is_nan() && y.is_nan())
}

///|
/// Whether `x` and `y` hold the same bits in every node lane over samples
/// `[0, n)`.
fn same_lanes(x : CompiledGraph, y : CompiledGraph, n : Int32) -> Bool {
  for lane in 0..<x.lane_of[x.nodes.length()] {
    for i in 0..<n {
      guard same_sample(x.lanes[lane].get(i), y.lanes[lane].get(i)) else {
        return false
      }
    }
  }
  true
}

///|
/// A store whose sample 0 is 40 samples long and sample 1 has no waveform.
fn render_store(gen : RenderGen) -> @dsp.SampleStore {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(64),
    capacity=ScalarCount(64),
  )
  let waveform = FixedArray::makei(40, _ => {
    Float::from_double(gen.between(-1.0, 1.0))
  })
  guard store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    )
    is None else {
    abort("the render store rejected its waveform")
  }
  store
}

///|
/// The same retunes and gates on each of `graphs`, instances of `nodes`.
fn RenderGen::retune_and_gate(
  self : RenderGen,
  nodes : Array[DspNode[Int32]],
  graphs : Array[CompiledGraph],
) -> Unit {
  for _ in 0..<self.next(3) {
    let position = self.next(nodes.length())
    let params = Array::from_fixed_array(@model.all_graph_params).filter(param => {
      @model.param_domain(nodes[position], param) is Some(_)
    })
    if !params.is_empty() {
      let param = params[self.next(params.length())]
      let domain = @model.param_domain(nodes[position], param).unwrap()
      let target : @model.ParamTarget = {
        live: position,
        node: position,
        param,
        domain,
      }
      let value = self.param_value(domain)
      for graph in graphs {
        graph.assign(target, value)
      }
    }
  }
  for position, node in nodes {
    if node is (Adsr(_) | Shape(_)) && self.next(2) == 0 {
      let open = self.next(2) == 0
      for graph in graphs {
        graph.gate(position, open)
      }
    }
  }
}

///|
/// Rendering an acyclic graph node by node over the block, and with any
/// span of its nodes (often all of them) sample by sample, gives the same
/// bits in every node's lanes over the samples heard, in the output and in
/// the replaced-sample count, whatever the block size, the retunes and
/// the gates between blocks: each node advances exactly the samples heard.
fn render_orders_agree(seed : Int32) -> Bool raise {
  let gen = RenderGen(seed)
  let (nodes, out_stereo) = gen.acyclic_graph()
  let size = 1 + gen.next(16)
  let context = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=size,
    samples=render_store(gen),
  )
  let program = build_graph_program(
    nodes,
    context,
    is_set=_ => false,
    channels=if out_stereo { Stereo } else { Mono },
  )
  let by_node = program.instantiate()
  let by_sample = program.instantiate()
  for _ in 0..<4 {
    gen.retune_and_gate(nodes, [by_node, by_sample])
    let length = if gen.next(3) == 0 { 1 + gen.next(size) } else { size }
    let count = by_node.nodes.length()
    let (from, until) = if gen.next(2) == 0 {
      (0, count)
    } else {
      let from = gen.next(count + 1)
      (from, from + gen.next(count - from + 1))
    }
    ignore(
      by_node.render_output(n=length, per_sample_from=0, per_sample_until=0),
    )
    ignore(
      by_sample.render_output(
        n=length,
        per_sample_from=from,
        per_sample_until=until,
      ),
    )
    for i in 0..<size {
      guard same_sample(by_node.left.get(i), by_sample.left.get(i)) &&
        same_sample(by_node.right.get(i), by_sample.right.get(i)) else {
        return false
      }
    }
    guard same_lanes(by_node, by_sample, length) &&
      by_node.last_sanitized_count == by_sample.last_sanitized_count else {
      return false
    }
  }
  true
}

///|
test "prop: an acyclic graph renders the same bits node by node and sample by sample" {
  @qc.quick_check_fn(
    seed => render_orders_agree(seed) catch { _ => false },
    max_success=3000,
  )
}

///|
fn same_fold(x : Float?, y : Float?) -> Bool {
  match (x, y) {
    (Some(x), Some(y)) => same_sample(x, y)
    (None, None) => true
    _ => false
  }
}

///|
/// `fold_constant` folds a `Mix` or `Calculate` whose inputs are both constant to
/// what it gives, and nothing else.
fn fold_constant_folds_constant_pairs(seed : Int32) -> Bool {
  let gen = RenderGen(seed)
  let (nodes, _) = gen.acyclic_graph()
  let count = nodes.length()
  nodes.push(DspNode::Mix(left=gen.next(count), right=gen.next(count)))
  for calculation in [@dsp.Calculation::Multiply, Divide, Max, Min] {
    nodes.push(
      DspNode::Calculate(
        left=gen.next(count),
        calculation~,
        right=gen.next(count),
      ),
    )
  }
  let constants = Array::makei(nodes.length(), _ => {
    if gen.next(3) == 0 {
      None
    } else {
      Some(Float::from_double(gen.level()))
    }
  })
  let constant_of = (input : Int32) => constants[input]
  for node in nodes {
    let want = match node {
      Mix(left~, right~) =>
        match (constants[left], constants[right]) {
          (Some(a), Some(b)) =>
            Some(Float::from_double(a.to_double() + b.to_double()))
          _ => None
        }
      Calculate(left~, right~, calculation~) =>
        match (constants[left], constants[right]) {
          (Some(a), Some(b)) => Some(calculation.of(a, b))
          _ => None
        }
      _ => None
    }
    guard same_fold(@model.fold_constant(node, constant_of), want) else {
      return false
    }
  }
  true
}

///|
test "prop: fold_constant folds exactly a Mix or Calculate of two constants" {
  @qc.quick_check_fn(fold_constant_folds_constant_pairs, max_success=2000)
}

///|
/// A random acyclic graph, or a product or `Mix` of a constant and a constant
/// or a noise read by a gain.
fn RenderGen::folding_graph(self : RenderGen) -> (Array[DspNode[Int32]], Bool) {
  guard self.next(2) == 0 else { return self.acyclic_graph() }
  let other = if self.next(2) == 0 {
    DspNode::Constant(value=self.level())
  } else {
    DspNode::Noise(seed=self.next(1000).reinterpret_as_uint())
  }
  let combined = if self.next(2) == 0 {
    DspNode::Calculate(left=0, calculation=Multiply, right=1)
  } else {
    DspNode::Mix(left=0, right=1)
  }
  (
    [
      DspNode::Constant(value=self.level()),
      other,
      combined,
      DspNode::Gain(
        input=2,
        amount=self.param_value(FiniteSignal),
        envelope=None,
      ),
      DspNode::Output(input=3),
    ],
    false,
  )
}

///|
/// The optimized compile of a graph renders the bits its unoptimized
/// compile renders, block after block, and folds only to constants in
/// their domain.
fn optimized_renders_like_unoptimized(seed : Int32) -> Bool raise {
  let gen = RenderGen(seed)
  let (nodes, out_stereo) = gen.folding_graph()
  let size = 1 + gen.next(16)
  let context = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=size,
    samples=render_store(gen),
  )
  let channels : Channels = if out_stereo { Stereo } else { Mono }
  let unoptimized = build_graph_program(
    nodes,
    context,
    is_set=_ => false,
    channels~,
  ).instantiate()
  let (analyzed, _) = AnalyzedGraph::analyze(nodes)
  guard analyzed
    .optimized_nodes()
    .iter()
    .all(node => @model.invalid_param(node) is None) else {
    return false
  }
  let optimized = build_template_program(analyzed, context, channels~, is_set=_ => {
    false
  }).instantiate()
  for _ in 0..<3 {
    unoptimized.process()
    optimized.process()
    for i in 0..<size {
      guard same_sample(unoptimized.left.get(i), optimized.left.get(i)) &&
        same_sample(unoptimized.right.get(i), optimized.right.get(i)) else {
        return false
      }
    }
    guard unoptimized.last_sanitized_count == optimized.last_sanitized_count else {
      return false
    }
  }
  true
}

///|
test "prop: an optimized graph renders the bits of its unoptimized compile" {
  @qc.quick_check_fn(
    seed => optimized_renders_like_unoptimized(seed) catch { _ => false },
    max_success=2000,
  )
}

///|
/// A finite frequency, often zero, negative or far above Nyquist.
fn RenderGen::frequency(self : RenderGen) -> Double {
  match self.next(4) {
    0 => self.level()
    _ => self.between(-24000.0, 24000.0)
  }
}

///|
/// A compiled oscillator renders as a lone oscillator stepping at its
/// frequency: after compile, after its frequency is set, and after a reset
/// restores the frequency it was compiled with.
fn oscillator_steps_at_its_frequency(seed : Int32) -> Bool raise {
  let gen = RenderGen(seed)
  let waveform = gen.waveform()
  let compiled_at = gen.frequency()
  let set_to = gen.frequency()
  let size = 1 + gen.next(16)
  let rate = @dsp.SampleRate(48000.0)
  let context = DspContext(sample_rate=rate, block_size=size)
  let graph = build_graph_program(
    [
      DspNode::Param(default=compiled_at),
      DspNode::Oscillator(
        input=0,
        waveform~,
        phase=None,
        feedback=None,
        pitch_mod=None,
      ),
      DspNode::Output(input=1),
    ],
    context,
    is_set=_ => false,
  ).instantiate()
  let target : @model.ParamTarget = {
    live: 0,
    node: 0,
    param: Value,
    domain: Finite,
  }
  let lone = @dsp.Oscillator()
  let renders = (freq_hz : Double) => {
    graph.process()
    let step = @dsp.PhaseStep::assume_valid_hz(freq_hz, rate)
    for i in 0..<size {
      guard same_sample(graph.left.get(i), lone.tick_waveform(waveform~, step~)) else {
        return false
      }
    }
    true
  }
  guard renders(compiled_at) else { return false }
  graph.assign(target, set_to)
  guard renders(set_to) else { return false }
  graph.reset_runtime_state()
  lone.reset()
  renders(compiled_at)
}

///|
test "prop: an oscillator steps at its frequency after compile, a set and a reset" {
  @qc.quick_check_fn(
    seed => oscillator_steps_at_its_frequency(seed) catch { _ => false },
    max_success=1000,
  )
}

///|
/// Whether `x` and `y`, with every envelope opened, render the same bits
/// and replace as many samples over three blocks.
fn renders_alike(
  x : CompiledGraph,
  y : CompiledGraph,
  nodes : Array[DspNode[Int32]],
  context : DspContext,
) -> Bool {
  for position, node in nodes {
    if node is (Adsr(_) | Shape(_)) {
      x.gate(position, true)
      y.gate(position, true)
    }
  }
  for _ in 0..<3 {
    x.process()
    y.process()
    for i in 0..<context.block_size {
      guard same_sample(x.left.get(i), y.left.get(i)) &&
        same_sample(x.right.get(i), y.right.get(i)) else {
        return false
      }
    }
    guard x.last_sanitized_count == y.last_sanitized_count else { return false }
  }
  true
}

///|
/// For every parameter of a node, `with_param` sets exactly that parameter,
/// as `param_value` reads it; setting it in a compiled graph renders as
/// compiling the graph with it set; and a reset then renders as compiling
/// the graph afresh.
fn params_agree_with_compile(seed : Int32) -> Bool raise {
  let gen = RenderGen(seed)
  let (nodes, out_stereo) = gen.acyclic_graph()
  let context = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=1 + gen.next(16),
    samples=render_store(gen),
  )
  let channels : Channels = if out_stereo { Stereo } else { Mono }
  let compile = (nodes : Array[DspNode[Int32]]) => {
    build_graph_program(nodes, context, is_set=_ => false, channels~).instantiate()
  }
  let position = gen.next(nodes.length())
  let node = nodes[position]
  for param in @model.all_graph_params {
    guard @model.param_domain(node, param) is Some(domain) else { continue }
    let value = gen.param_value(domain)
    let changed = @model.with_param(node, param, value)
    guard changed.kind() == node.kind() &&
      changed.inputs() == node.inputs() &&
      @model.all_graph_params
      .iter()
      .all(other => {
        @model.param_value(changed, other) ==
        (if other == param {
          Some(value)
        } else {
          @model.param_value(node, other)
        })
      }) &&
      @model.param_value(node, param) is Some(before) &&
      @model.with_param(changed, param, before) == node else {
      return false
    }
    let set = compile(nodes)
    set.assign({ live: position, node: position, param, domain, }, value)
    let edited = nodes.copy()
    edited[position] = changed
    guard renders_alike(set, compile(edited), nodes, context) else {
      return false
    }
    set.reset_runtime_state()
    guard renders_alike(set, compile(nodes), nodes, context) else {
      return false
    }
  }
  true
}

///|
test "prop: with_param, assign and reset agree with param_value and compile" {
  @qc.quick_check_fn(
    seed => params_agree_with_compile(seed) catch { _ => false },
    max_success=2000,
  )
}

///|
test "panic with_param aborts on a parameter its node does not have" {
  let node : DspNode[Int32] = DspNode::Constant(value=1.0)
  ignore(@model.with_param(node, Q, 1.0))
}
