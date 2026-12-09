///|
test "compiled dsp rejects feedback cycles through output document" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("gain")),
    ("gain", @graph.DspNode::gain("out", HALF_GAIN)),
  ])

  assert_true(
    try @graph.Dsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
}

///|
/// A node of a feedback graph, reading other nodes by index: a constant,
/// gain, clip, mix, mul, pan, mixdown or envelope gain.
priv enum LoopOp {
  Level(Double)
  Scale(Int32, Double)
  Limit(Int32, Double)
  Sum(Int32, Int32)
  Product(Int32, Int32)
  Spread(Int32, Double)
  Fold(Int32)
  Shape(Int32, Int32, Double)
}

///|
fn LoopOp::inputs(self : LoopOp) -> Array[Int32] {
  match self {
    Level(_) => []
    Scale(input, _) | Limit(input, _) | Spread(input, _) | Fold(input) =>
      [input]
    Sum(left, right) | Product(left, right) | Shape(left, right, _) =>
      [left, right]
  }
}

///|
fn loop_name(index : Int32) -> String {
  "f\{index}"
}

///|
fn LoopOp::node(self : LoopOp) -> @graph.DspNode {
  match self {
    Level(value) => @graph.DspNode::constant(value)
    Scale(input, amount) => @graph.DspNode::gain(loop_name(input), amount)
    Limit(input, threshold) => @graph.DspNode::clip(loop_name(input), threshold)
    Sum(left, right) => @graph.DspNode::mix(loop_name(left), loop_name(right))
    Product(left, right) =>
      @graph.DspNode::mul(loop_name(left), loop_name(right))
    Spread(input, position) => @graph.DspNode::pan(loop_name(input), position)
    Fold(input) => @graph.DspNode::stereo_mixdown(loop_name(input))
    Shape(input, envelope, amount) =>
      @graph.DspNode::envelope_gain(
        input=loop_name(input),
        envelope=loop_name(envelope),
        amount~,
      )
  }
}

///|
/// A level or gain: mostly in [-1, 1], else zero or so large that sums and
/// products of it overflow.
fn loop_value(
  gen : ChannelsGen,
  peak~ : Double = 3.4028234663852886e38,
) -> Double {
  match gen.next(8) {
    0 => 0.0
    1 | 2 => gen.between(-1.0, 1.0) * peak
    _ => gen.between(-1.0, 1.0)
  }
}

///|
/// A clip threshold: mostly in [0.1, 1.5], else one an overflowing input
/// still clips to.
fn loop_threshold(gen : ChannelsGen) -> Double {
  if gen.next(6) == 0 {
    1.0e300
  } else {
    gen.between(0.1, 1.5)
  }
}

///|
/// A constant, then random nodes reading any node of the right channel
/// count, later ones and themselves included, and whether each is stereo. A
/// stereo gain or clip reads an earlier stereo node, so every stereo chain
/// starts at a pan.
fn loop_ops(gen : ChannelsGen) -> (Array[LoopOp], Array[Bool]) {
  let count = 2 + gen.next(6)
  let kinds : Array[Int32] = []
  let stereo : Array[Bool] = []
  for index in 0..<count {
    // Pans and gains weigh double, so stereo chains are common.
    let kind = if index == 0 {
      0
    } else {
      [0, 1, 1, 2, 3, 4, 5, 5, 6, 7][gen.next(10)]
    }
    kinds.push(kind)
    stereo.push(
      kind == 5 ||
      ((kind == 1 || kind == 2) && stereo.contains(true) && gen.next(3) != 0),
    )
  }
  let monos = Array::makei(count, i => i).filter(i => !stereo[i])
  let stereos = Array::makei(count, i => i).filter(i => stereo[i])
  // Half the graphs read only earlier nodes where they can: acyclic and
  // declared in order, so constant subgraphs fold. The rest favour later
  // nodes, so cycles are common.
  let forward = gen.next(2) == 0
  let pick = (pool : Array[Int32], index : Int32) => {
    let earlier = pool.filter(i => i < index)
    let later = pool.filter(i => i >= index)
    let from = if forward {
      if earlier.length() > 0 {
        earlier
      } else {
        pool
      }
    } else if later.length() > 0 && gen.next(2) == 0 {
      later
    } else {
      pool
    }
    from[gen.next(from.length())]
  }
  let ops = Array::makei(count, index => {
    let mono = () => pick(monos, index)
    let same = () => {
      if stereo[index] {
        let earlier = stereos.filter(i => i < index)
        earlier[gen.next(earlier.length())]
      } else {
        mono()
      }
    }
    match kinds[index] {
      1 => Scale(same(), loop_value(gen))
      2 => Limit(same(), loop_threshold(gen))
      3 => Sum(mono(), mono())
      4 => Product(mono(), mono())
      5 => Spread(mono(), gen.between(-1.0, 1.0))
      6 if stereos.length() > 0 => Fold(pick(stereos, index))
      7 => Shape(mono(), mono(), loop_value(gen))
      _ => Level(loop_value(gen, peak=1.7976931348623157e308))
    }
  })
  match (forward, gen.next(3)) {
    (false, 0) => {
      // A two-node cycle read through both inputs of one node: which edge
      // closes it depends on the order the walk takes the inputs.
      let (first, second) = (count, count + 1)
      ops.push(Sum(second, pick(monos, count)))
      ops.push(Scale(first, loop_value(gen)))
      ops.push(
        if gen.next(2) == 0 {
          Sum(first, second)
        } else {
          Product(second, first)
        },
      )
      stereo.push_iter([false, false, false].iter())
    }
    (false, 1) => {
      // A loop through a pan, a stereo gain and a mixdown back into a mix:
      // walked from the stereo gain, the mixdown's stereo input closes it.
      ops.push(Sum(pick(monos, count), count + 3))
      ops.push(Spread(count, gen.between(-1.0, 1.0)))
      ops.push(Scale(count + 1, loop_value(gen)))
      ops.push(Fold(count + 2))
      stereo.push_iter([false, true, true, false].iter())
    }
    _ => ()
  }
  (ops, stereo)
}

///|
/// A graph of constants, gains, clips, mixes, muls, pans, mixdowns and
/// envelope gains plays as a per-sample interpreter: a depth-first walk from
/// the output, each node's inputs in order, runs every node after its
/// inputs, and an input that closes a cycle reads its source's previous
/// sample, zero at first. Runtime retunes take effect from the next block.
/// Each output sample is the walk's, raw arithmetic overflowing to
/// infinities and NaN included, except that a non-finite one plays as 0;
/// each block's sanitized count is how many it replaced.
fn feedback_graph_interprets(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let (ops, stereo) = loop_ops(gen)
  let count = ops.length()
  let stereo_out = stereo.contains(true) && gen.next(2) == 0
  let heard = Array::makei(count, i => i).filter(i => stereo[i] == stereo_out)
  // The last node of its channel count reads the most of the graph.
  let out = if gen.next(2) == 0 {
    heard[heard.length() - 1]
  } else {
    heard[gen.next(heard.length())]
  }
  let entries = Array::makei(count, i => (loop_name(i), ops[i].node()))
  entries.push(("out", @graph.DspNode::output(loop_name(out))))
  let document = @graph.GraphDocument::of(entries)
  // The walk: the order nodes run in, and which input slots close a cycle.
  let marks = Array::make(count, 0)
  let order : Array[Int32] = []
  let closing = Array::makei(count, _ => [false, false])
  fn visit(index : Int32) -> Unit {
    marks[index] = 1
    for slot, input in ops[index].inputs() {
      match marks[input] {
        0 => visit(input)
        1 => closing[index][slot] = true
        _ => ()
      }
    }
    marks[index] = 2
    order.push(index)
  }
  visit(out)
  let size = 1 + gen.next(16)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=size)
  let template = controlled(document)
  let dsp = @graph.Dsp::compile(
    template,
    ctx,
    channels=rig_channels(stereo_out),
  )
  let play = dsp_rig(dsp, ctx).block
  let set = (key, value) => dsp.set(key, value)
  let sanitized = () => dsp.last_sanitized_count()
  let left = Array::make(count, 0.0)
  let right = Array::make(count, 0.0)
  let last_left = Array::make(count, 0.0)
  let last_right = Array::make(count, 0.0)
  let clean = (value : Double) => {
    if @dsp.is_finite(value) {
      value
    } else {
      0.0
    }
  }
  for _ in 0..<4 {
    let wanted_left = []
    let wanted_right = []
    for _ in 0..<size {
      for index in order {
        let read = slot => {
          let input = ops[index].inputs()[slot]
          if closing[index][slot] {
            (last_left[input], last_right[input])
          } else {
            (left[input], right[input])
          }
        }
        let (l, r) = match ops[index] {
          Level(value) => (value, 0.0)
          Scale(_, amount) => {
            let (l, r) = read(0)
            let gain = Float::from_double(amount).to_double()
            (l * gain, r * gain)
          }
          Limit(_, threshold) => {
            let (l, r) = read(0)
            (
              l.clamp(min=-threshold, max=threshold),
              r.clamp(min=-threshold, max=threshold),
            )
          }
          Sum(_, _) => (read(0).0 + read(1).0, 0.0)
          Product(_, _) => (read(0).0 * read(1).0, 0.0)
          Shape(_, _, amount) =>
            (
              Float::from_double(read(0).0 * read(1).0).to_double() *
              Float::from_double(amount).to_double(),
              0.0,
            )
          Spread(_, position) => {
            let value = read(0).0
            let position = @dsp.PanPosition::or_abort(position)
            (
              value *
              Float::from_double(@dsp.pan_left_gain(position)).to_double(),
              value *
              Float::from_double(@dsp.pan_right_gain(position)).to_double(),
            )
          }
          Fold(_) => {
            let (l, r) = read(0)
            ((l + r) * 0.5, 0.0)
          }
        }
        left[index] = Float::from_double(l).to_double()
        right[index] = Float::from_double(r).to_double()
      }
      for index in order {
        last_left[index] = left[index]
        last_right[index] = right[index]
      }
      wanted_left.push(left[out])
      wanted_right.push(right[out])
    }
    let got = play()
    let mut replaced = 0
    for i, want in wanted_left {
      guard got[i] == clean(want) &&
        (!stereo_out || got[size + i] == clean(wanted_right[i])) else {
        return false
      }
      if !@dsp.is_finite(want) {
        replaced += 1
      }
      if stereo_out && !@dsp.is_finite(wanted_right[i]) {
        replaced += 1
      }
    }
    guard sanitized() == replaced else { return false }
    // Retune a live gain, clip or pan.
    let index = order[gen.next(order.length())]
    let retune : (@graph.GraphParam, Double, (Double) -> LoopOp)? = match
      ops[index] {
      Scale(input, _) => Some((Amount, loop_value(gen), v => Scale(input, v)))
      Shape(input, envelope, _) =>
        Some((Amount, loop_value(gen), v => Shape(input, envelope, v)))
      Limit(input, _) =>
        Some((Threshold, loop_threshold(gen), v => Limit(input, v)))
      Spread(input, _) =>
        Some((Position, gen.between(-1.0, 1.0), v => Spread(input, v)))
      _ => None
    }
    if retune is Some((param, value, op)) {
      guard set(Param(loop_name(index), param), value) is None else {
        return false
      }
      ops[index] = op(value)
    }
  }
  true
}

///|
test "prop: a feedback graph plays as a per-sample interpreter whose cycles read the previous sample" {
  @qc.quick_check_fn(
    seed => feedback_graph_interprets(seed) catch { _ => false },
    max_success=500,
  )
}
