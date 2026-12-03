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
fn RenderGen::param_value(
  self : RenderGen,
  domain : @model.ParamDomain,
) -> Double {
  match domain {
    Finite => self.level()
    NonNegative => self.stage_time()
    UnitInterval => self.between(0.0, 1.0)
    Positive => if self.next(6) == 0 { 1.0e300 } else { self.between(0.1, 4.0) }
    Cutoff => self.between(20.0, 20000.0)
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
/// A node reading no input.
fn RenderGen::source(self : RenderGen) -> DspNode {
  match self.next(5) {
    0 => DspNode::constant(self.level())
    1 =>
      DspNode::oscillator(
        self.waveform(),
        if self.next(3) == 0 {
          self.level()
        } else {
          self.between(20.0, 4000.0)
        },
      )
    2 => DspNode::noise(self.next(1000).reinterpret_as_uint())
    3 =>
      DspNode::sample_player(
        number=self.next(2).to_double(),
        pitch=self.between(48.0, 72.0),
        speed=self.between(-2.0, 2.0),
        begin=self.between(0.0, 0.5),
        end=self.between(0.5, 1.0),
      )
    _ =>
      DspNode::adsr(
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
fn RenderGen::acyclic_graph(self : RenderGen) -> (Array[DspNode], Bool) {
  let nodes : Array[DspNode] = [self.source()]
  let stereo = [false]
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
    let (node, is_stereo) = match self.next(13) {
      0 => (DspNode::oscillator_from(mono(), self.waveform()), false)
      1 | 2 => {
        let input = any()
        (
          DspNode::biquad(
            input~,
            mode=match self.next(3) {
              0 => LowPass
              1 => HighPass
              _ => BandPass
            },
            cutoff_hz=self.between(20.0, 23900.0),
            q=if self.next(6) == 0 { 1.0e300 } else { self.between(0.1, 4.0) },
          ),
          stereo[input],
        )
      }
      3 => {
        let input = any()
        let max_delay = (1 + self.next(24)).to_double() / 48000.0
        (
          DspNode::delay(
            input~,
            max_delay~,
            delay=if self.next(3) == 0 {
              0.0
            } else {
              max_delay * self.between(0.0, 1.0)
            },
            feedback=self.between(-0.99, 0.99),
          ),
          stereo[input],
        )
      }
      4 | 5 => {
        let input = any()
        (DspNode::gain(input, self.level()), stereo[input])
      }
      6 => {
        let input = any()
        (
          DspNode::clip(
            input,
            if self.next(6) == 0 {
              1.0e300
            } else {
              self.between(0.1, 1.5)
            },
          ),
          stereo[input],
        )
      }
      7 =>
        (
          DspNode::envelope_gain(
            input=mono(),
            envelope=mono(),
            amount=self.level(),
          ),
          false,
        )
      8 => (DspNode::mul(mono(), mono()), false)
      9 => (DspNode::mix(mono(), mono()), false)
      10 => (DspNode::pan(mono(), self.between(-1.5, 1.5)), true)
      11 if !stereos.is_empty() =>
        (DspNode::stereo_mixdown(stereos[self.next(stereos.length())]), false)
      _ => (self.source(), false)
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
  let kept : Array[DspNode] = []
  for index, node in nodes {
    if reached[index] {
      position[index] = kept.length()
      kept.push(@model.map_node_inputs(node, input => position[input]))
    }
  }
  kept.push(DspNode::output(position[out]))
  (kept, out_stereo)
}

///|
/// The same bits, or both NaN.
fn same_sample(x : Double, y : Double) -> Bool {
  x.reinterpret_as_uint64() == y.reinterpret_as_uint64() ||
  (x.is_nan() && y.is_nan())
}

///|
fn same_lanes(
  x : FixedArray[AudioBuffer],
  y : FixedArray[AudioBuffer],
  lanes : Int32,
  n : Int32,
) -> Bool {
  for lane in 0..<lanes {
    for i in 0..<n {
      guard same_sample(x[lane].get(i), y[lane].get(i)) else { return false }
    }
  }
  true
}

///|
/// Render one block of `graph` into `left` (and `right` when `stereo`), the
/// nodes from `from` up to `until` sample by sample, the others each over
/// the whole block in turn.
fn render_block(
  graph : CompiledGraph,
  context : DspContext,
  stereo : Bool,
  left : AudioBuffer,
  right : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  if stereo {
    graph.process_stereo(
      context,
      left,
      right,
      per_sample_from=from,
      per_sample_until=until,
    )
  } else {
    graph.process_mono(
      context,
      left,
      per_sample_from=from,
      per_sample_until=until,
    )
  }
}

///|
/// A store whose sample 0 is 40 samples long and sample 1 has no waveform.
fn render_store(gen : RenderGen) -> @dsp.SampleStore {
  let store = @dsp.SampleStore(entries=2, max_length=64, capacity=64)
  let waveform = FixedArray::makei(40, _ => {
    Float::from_double(gen.between(-1.0, 1.0))
  })
  guard store.register(0, waveform, root_pitch=60.0) is None else {
    abort("the render store rejected its waveform")
  }
  store
}

///|
/// Rendering an acyclic graph node by node over the block, and with any
/// span of its nodes (often all of them) sample by sample, gives the same
/// bits in every node's lanes over the samples heard, in the output and in
/// the replaced-sample count, whatever the output length, the retunes and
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
  let names = FixedArray::makei(nodes.length(), i => "n\{i}")
  let program = build_graph_program(
    nodes,
    names,
    context,
    if out_stereo {
      Stereo
    } else {
      Mono
    },
  )
  let by_node = program.instantiate()
  let by_sample = program.instantiate()
  for _ in 0..<4 {
    // Retunes and gates, the same for both.
    for _ in 0..<gen.next(3) {
      let position = gen.next(nodes.length())
      let params = Array::from_fixed_array(@model.all_graph_params).filter(param => {
        @model.param_domain(nodes[position], param) is Some(_)
      })
      if !params.is_empty() {
        let param = params[gen.next(params.length())]
        let domain = @model.param_domain(nodes[position], param).unwrap()
        let target : @model.ParamTarget = {
          node: position,
          name: names[position],
          param,
          domain,
        }
        let value = gen.param_value(domain)
        by_node.assign(target, value)
        by_sample.assign(target, value)
      }
    }
    for position, node in nodes {
      if node is Adsr(_) && gen.next(2) == 0 {
        let open = gen.next(2) == 0
        by_node.gate(position, open)
        by_sample.gate(position, open)
      }
    }
    let length = if gen.next(3) == 0 { 1 + gen.next(size) } else { size }
    let node_left = AudioBuffer::filled(length)
    let node_right = AudioBuffer::filled(length)
    let sample_left = AudioBuffer::filled(length)
    let sample_right = AudioBuffer::filled(length)
    let count = by_node.nodes.length()
    let (from, until) = if gen.next(2) == 0 {
      (0, count)
    } else {
      let from = gen.next(count + 1)
      (from, from + gen.next(count - from + 1))
    }
    render_block(by_node, context, out_stereo, node_left, node_right, 0, 0)
    render_block(
      by_sample, context, out_stereo, sample_left, sample_right, from, until,
    )
    guard same_lanes(by_node.buffers, by_sample.buffers, count, length) &&
      same_lanes(by_node.left_buffers, by_sample.left_buffers, count, length) &&
      same_lanes(by_node.right_buffers, by_sample.right_buffers, count, length) &&
      same_lanes(
        [node_left, node_right],
        [sample_left, sample_right],
        2,
        length,
      ) &&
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
/// Folding a foldable node over constant inputs gives the bits the compiled
/// node computes from those constants, on every sample.
fn fold_matches_render(seed : Int32) -> Bool raise {
  let gen = RenderGen(seed)
  let a = gen.level()
  let b = gen.level()
  let threshold = if gen.next(6) == 0 { 1.0e300 } else { gen.between(0.1, 1.5) }
  let graphs : Array[Array[DspNode]] = [
    [DspNode::constant(a), DspNode::output(0)],
    [DspNode::constant(a), DspNode::gain(0, gen.level()), DspNode::output(1)],
    [
      DspNode::constant(a),
      DspNode::constant(b),
      DspNode::envelope_gain(input=0, envelope=1, amount=gen.level()),
      DspNode::output(2),
    ],
    [
      DspNode::constant(a),
      DspNode::constant(b),
      DspNode::mul(0, 1),
      DspNode::output(2),
    ],
    [
      DspNode::constant(a),
      DspNode::constant(b),
      DspNode::mix(0, 1),
      DspNode::output(2),
    ],
    [DspNode::constant(a), DspNode::clip(0, threshold), DspNode::output(1)],
  ]
  let size = 1 + gen.next(16)
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=size)
  for nodes in graphs {
    let folded = nodes.length() - 2
    let program = build_graph_program(
      nodes,
      FixedArray::makei(nodes.length(), i => "n\{i}"),
      context,
      Mono,
    )
    let graph = program.instantiate()
    Dsp(graph).process(context, AudioBuffer::filled(size))
    let want = @model.node_fold_value(nodes[folded], a, b)
    let lane = graph.buffers[program.index_map[folded]]
    for i in 0..<size {
      guard same_sample(lane.get(i), want) else { return false }
    }
  }
  true
}

///|
test "prop: a folded node gives the bits its compiled node computes" {
  @qc.quick_check_fn(
    seed => fold_matches_render(seed) catch { _ => false },
    max_success=500,
  )
}
