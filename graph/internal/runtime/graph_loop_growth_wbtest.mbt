///|
/// Whether an `Ago` of `nodes` could get louder at every turn. A host sets the node
/// `set`.
fn can_grow(nodes : Array[DspNode[Int32]], set~ : Int32 = -1) -> Bool raise {
  let context = DspContext(sample_rate=SampleRate(1000.0), block_size=16)
  build_graph_program(nodes, context, channels=Mono, is_set=index => {
    index == set
  }).can_grow.any(each => each)
}

///|
fn gain_of(input : Int32, amount : Double) -> DspNode[Int32] {
  DspNode::Gain(input~, amount~, envelope=None)
}

///|
test "a gain that a host can set could be any" {
  // x + 0.5 * the past of it.
  let nodes = [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=4, time=0, longest=0.1),
    gain_of(2, 0.5),
    DspNode::Mix(left=1, right=3),
    DspNode::Output(input=4),
  ]
  assert_false(can_grow(nodes))
  assert_true(can_grow(nodes, set=3))
  nodes[3] = gain_of(2, 1.0)
  assert_true(can_grow(nodes))
}

///|
test "nobody knows what a loop of the other kind adds to a turn" {
  // x + 0.5 * the past of it + 0.3 * itself one sample ago.
  let nodes = [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=5, time=0, longest=0.1),
    gain_of(2, 0.5),
    DspNode::Mix(left=1, right=3),
    DspNode::Mix(left=4, right=6),
    gain_of(5, 0.3),
    DspNode::Output(input=5),
  ]
  assert_true(can_grow(nodes))
}

///|
/// Two pasts, `a` and `b`. Into `a` go `aa * a + ab * b`, into `b` go
/// `x + ba * a + bb * b`.
fn crossed(
  aa : Double,
  ab : Double,
  ba : Double,
  bb : Double,
) -> Array[DspNode[Int32]] {
  [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=6, time=0, longest=0.1),
    DspNode::Ago(input=10, time=0, longest=0.1),
    gain_of(2, aa),
    gain_of(3, ab),
    DspNode::Mix(left=4, right=5),
    gain_of(2, ba),
    gain_of(3, bb),
    DspNode::Mix(left=7, right=8),
    DspNode::Mix(left=1, right=9),
    DspNode::Output(input=10),
  ]
}

///|
test "loops that cross are followed for several turns" {
  // After one turn 1.2 and 0.6, after two 0.3 * 1.2 + 0.9 * 0.6 = 0.9 and 0.42.
  assert_false(can_grow(crossed(0.3, 0.9, 0.1, 0.5)))
  // 1.8 and 0.6, 2.16 and 0.96, 2.81 and 1.18.
  assert_true(can_grow(crossed(0.9, 0.9, 0.5, 0.1)))
}

///|
/// `x + gain * warm(past)`, with an amount.
fn bent_loop(
  gain : Double,
  amount~ : DspNode[Int32] = DspNode::Constant(value=2.0),
) -> Array[DspNode[Int32]] {
  [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=5, time=0, longest=0.1),
    DspNode::Waveshape(input=2, curve=Warm, amount=6),
    gain_of(3, gain),
    DspNode::Mix(left=1, right=4),
    amount,
    DspNode::Output(input=5),
  ]
}

///|
test "a bend makes a loop louder by its largest gain" {
  // sqrt(1 + 2²) is 2.236, so 0.98 and 1.01.
  assert_false(can_grow(bent_loop(0.44)))
  assert_true(can_grow(bent_loop(0.45)))
  // Any amount: sqrt(1 + 100²).
  assert_true(can_grow(bent_loop(0.44), set=6))
  assert_false(can_grow(bent_loop(0.0099), set=6))
  // From 1 to 0: at most sqrt(1 + 1²), so 0.99 and 1.004.
  assert_false(can_grow(bent_loop(0.7, amount=struck())))
  assert_true(can_grow(bent_loop(0.71, amount=struck())))
  // The loop moves its own amount.
  assert_true(can_grow(bent_loop(0.0099, amount=gain_of(2, 1.0))))
}

///|
test "a bent wave that multiplies a loop counts as loud as the bend makes it" {
  // The past times `gain * warm(0.5 * noise)`, which is 1 at most and not 0.5.
  let nodes = gain => {
    [
      DspNode::Constant(value=0.1),
      DspNode::Noise(seed=1),
      DspNode::Ago(input=7, time=0, longest=0.1),
      gain_of(1, 0.5),
      DspNode::Waveshape(input=3, curve=Warm, amount=8),
      gain_of(4, gain),
      DspNode::Calculate(left=2, calculation=Multiply, right=5),
      DspNode::Mix(left=1, right=6),
      DspNode::Constant(value=2.0),
      DspNode::Output(input=7),
    ]
  }
  assert_false(can_grow(nodes(0.9)))
  assert_true(can_grow(nodes(1.1)))
}

///|
/// `x` and the past of it through `node`, which reads node 2, with a constant 5.0 at node 6.
fn loop_through(
  node : DspNode[Int32],
  then~ : DspNode[Int32],
) -> Array[DspNode[Int32]] {
  [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=5, time=0, longest=0.1),
    node,
    then,
    DspNode::Mix(left=1, right=4),
    DspNode::Constant(value=5.0),
    DspNode::Output(input=5),
  ]
}

///|
test "steps can keep a loop at one level, and a held value cannot" {
  // What is at half a step is a whole one after it.
  let crushed = gain => {
    loop_through(
      DspNode::Waveshape(input=2, curve=Crush, amount=6),
      then=gain_of(3, gain),
    )
  }
  assert_false(can_grow(crushed(0.49)))
  assert_true(can_grow(crushed(0.51)))
  let held = then => loop_through(DspNode::SampleHold(input=2, rate=6), then~)
  assert_false(can_grow(held(gain_of(3, 0.99))))
  assert_true(can_grow(held(gain_of(3, 1.0))))
  // A filter can get louder from what is held, though 0.9 comes back without one.
  let filtered = node => {
    let nodes = loop_through(
      node,
      then=DspNode::Filter(input=3, mode=LowPass, cutoff=6, q=0.5),
    )
    nodes.push(gain_of(2, 0.9))
    nodes
  }
  assert_true(can_grow(filtered(DspNode::SampleHold(input=8, rate=6))))
  assert_false(can_grow(filtered(gain_of(8, 1.0))))
}

///|
/// `x + gain * what node 5 gives`, with `x` at node 1 and the past at node 2. `calculated`
/// are the nodes from 5 on.
fn calculated_loop(
  gain : Double,
  calculated : Array[DspNode[Int32]],
) -> Array[DspNode[Int32]] {
  [
    DspNode::Constant(value=0.1),
    DspNode::Noise(seed=1),
    DspNode::Ago(input=4, time=0, longest=0.1),
    gain_of(5, gain),
    DspNode::Mix(left=1, right=3),
    ..calculated,
    DspNode::Output(input=4),
  ]
}

///|
test "a limit makes no loop louder" {
  // 0.5 at most, and -0.5 at least.
  let limited = [
    DspNode::Calculate(left=6, calculation=Max, right=8),
    DspNode::Calculate(left=2, calculation=Min, right=7),
    DspNode::Constant(value=0.5),
    DspNode::Constant(value=-0.5),
  ]
  assert_false(can_grow(calculated_loop(0.99, limited)))
  assert_true(can_grow(calculated_loop(1.0, limited)))
  // The larger of two pasts: sqrt(2) is 1.414, so 0.99 and 1.004.
  let either = [
    DspNode::Calculate(left=2, calculation=Max, right=6),
    DspNode::Ago(input=4, time=7, longest=0.5),
    DspNode::Constant(value=0.5),
  ]
  assert_false(can_grow(calculated_loop(0.7, either)))
  assert_true(can_grow(calculated_loop(0.71, either)))
}

///|
test "a divisor makes a loop louder by as much as it comes near to 0" {
  // Over 0.5, -0.5, and 0.5 or more.
  let halves = [
    [
      DspNode::Calculate(left=2, calculation=Divide, right=6),
      DspNode::Constant(value=0.5),
    ],
    [
      DspNode::Calculate(left=2, calculation=Divide, right=6),
      DspNode::Constant(value=-0.5),
    ],
    [
      DspNode::Calculate(left=2, calculation=Divide, right=6),
      DspNode::Calculate(left=1, calculation=Max, right=7),
      DspNode::Constant(value=0.5),
    ],
  ]
  for half in halves {
    assert_false(can_grow(calculated_loop(0.49, half)))
    assert_true(can_grow(calculated_loop(0.5, half)))
  }
  // Noise comes to 0, which counts as 0.001.
  let noise = [DspNode::Calculate(left=2, calculation=Divide, right=1)]
  assert_false(can_grow(calculated_loop(0.0009, noise)))
  assert_true(can_grow(calculated_loop(0.0011, noise)))
  // The loop moves the divisor.
  let own = [
    DspNode::Calculate(left=1, calculation=Divide, right=6),
    DspNode::Calculate(left=2, calculation=Max, right=7),
    DspNode::Constant(value=0.5),
  ]
  assert_true(can_grow(calculated_loop(0.0001, own)))
}

///|
test "what multiplies a loop counts as far as its limits let it go" {
  // The past times a fall less 0.9, which goes from -0.9 to 0.1.
  let nodes = [
    DspNode::Calculate(left=2, calculation=Multiply, right=6),
    DspNode::Mix(left=7, right=8),
    struck(),
    DspNode::Constant(value=-0.9),
  ]
  assert_false(can_grow(calculated_loop(1.1, nodes)))
  assert_true(can_grow(calculated_loop(1.12, nodes)))
}

///|
test "a clip that a host sets still makes nothing louder" {
  // The past times 0.9 * noise, clipped.
  let nodes = [
    DspNode::Calculate(left=2, calculation=Multiply, right=6),
    DspNode::Clip(input=7, threshold=0.5),
    gain_of(1, 0.9),
  ]
  assert_false(can_grow(calculated_loop(1.0, nodes)))
  assert_false(can_grow(calculated_loop(1.0, nodes), set=6))
  assert_true(can_grow(calculated_loop(1.2, nodes), set=6))
}

///|
fn struck() -> DspNode[Int32] {
  DspNode::Shape(
    attack=0.0,
    hold=@dsp.FOREVER,
    decay=0.1,
    sustain=0.0,
    release=@dsp.FOREVER,
    ends_with_note=false,
  )
}
