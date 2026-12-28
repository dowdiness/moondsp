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
  DspNode::gain(input, amount)
}

///|
test "a gain that a host can set could be any" {
  // x + 0.5 * the past of it.
  let nodes = [
    DspNode::constant(0.1),
    DspNode::noise(1),
    DspNode::ago(input=4, time=0, longest=0.1),
    gain_of(2, 0.5),
    DspNode::mix(1, 3),
    DspNode::output(4),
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
    DspNode::constant(0.1),
    DspNode::noise(1),
    DspNode::ago(input=5, time=0, longest=0.1),
    gain_of(2, 0.5),
    DspNode::mix(1, 3),
    DspNode::mix(4, 6),
    gain_of(5, 0.3),
    DspNode::output(5),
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
    DspNode::constant(0.1),
    DspNode::noise(1),
    DspNode::ago(input=6, time=0, longest=0.1),
    DspNode::ago(input=10, time=0, longest=0.1),
    gain_of(2, aa),
    gain_of(3, ab),
    DspNode::mix(4, 5),
    gain_of(2, ba),
    gain_of(3, bb),
    DspNode::mix(7, 8),
    DspNode::mix(1, 9),
    DspNode::output(10),
  ]
}

///|
test "loops that cross are followed for several turns" {
  // After one turn 1.2 and 0.6, after two 0.3 * 1.2 + 0.9 * 0.6 = 0.9 and 0.42.
  assert_false(can_grow(crossed(0.3, 0.9, 0.1, 0.5)))
  // 1.8 and 0.6, 2.16 and 0.96, 2.81 and 1.18.
  assert_true(can_grow(crossed(0.9, 0.9, 0.5, 0.1)))
}
