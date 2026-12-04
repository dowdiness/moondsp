///|
test "prop: nodes are equal exactly when their authored values are, NaN equal to NaN" {
  @qc.quick_check_fn(
    fn(input : (UInt64, UInt64, UInt32)) {
      let (first, other, pick) = input
      let value = any_double(first)
      let (a, b) = match pick % 5U {
        0U => (value, value)
        1U => (value, -value)
        2U => (value, 0.0 / 0.0)
        3U => (0.0, -0.0)
        _ => (value, any_double(other))
      }
      let same = same_value(a, b)
      (@graph.DspNode::constant(a) == @graph.DspNode::constant(b)) == same &&
      (@graph.DspNode::gain("src", a) == @graph.DspNode::gain("src", b)) == same
    },
    max_success=500,
  )
}

///|
/// A node of constructor `tag`, reading `inputs`, with values `values`.
priv struct AuthoredNode {
  tag : Int32
  inputs : Array[String]
  values : Array[Double]
}

///|
fn AuthoredNode::random(gen : ChannelsGen, tag : Int32) -> AuthoredNode {
  let names = ["a", "b"]
  let doubles = [0.5, 1.0, 0.0, -0.0, 0.0 / 0.0]
  let (input_count, value_count) = match tag {
    0 | 1 | 7 | 11 | 13 => (if tag < 2 { 0 } else { 1 }, 1)
    2 | 12 | 14 => (1, 0)
    3 | 9 | 10 => (2, 0)
    4 => (0, 0)
    5 => (1, 2)
    6 => (1, 3)
    8 => (2, 1)
    15 => (0, 4)
    _ => (0, 5)
  }
  {
    tag,
    inputs: Array::makei(input_count, _ => names[gen.next(names.length())]),
    values: Array::makei(value_count, _ => doubles[gen.next(doubles.length())]),
  }
}

///|
fn AuthoredNode::build(self : AuthoredNode) -> @graph.DspNode {
  let i = self.inputs
  let v = self.values
  match self.tag {
    0 => @graph.DspNode::constant(v[0])
    1 => @graph.DspNode::oscillator(Sine, v[0])
    2 => @graph.DspNode::oscillator_from(i[0], Sine)
    3 => @graph.DspNode::oscillator_from(i[0], Sine, phase=i[1])
    4 => @graph.DspNode::noise(7)
    5 =>
      @graph.DspNode::biquad(input=i[0], mode=LowPass, cutoff_hz=v[0], q=v[1])
    6 =>
      @graph.DspNode::delay(
        input=i[0],
        max_delay=v[0],
        delay=v[1],
        feedback=v[2],
      )
    7 => @graph.DspNode::gain(i[0], v[0])
    8 => @graph.DspNode::envelope_gain(input=i[0], envelope=i[1], amount=v[0])
    9 => @graph.DspNode::mul(i[0], i[1])
    10 => @graph.DspNode::mix(i[0], i[1])
    11 => @graph.DspNode::clip(i[0], v[0])
    12 => @graph.DspNode::output(i[0])
    13 => @graph.DspNode::pan(i[0], v[0])
    14 => @graph.DspNode::stereo_mixdown(i[0])
    15 =>
      @graph.DspNode::adsr(attack=v[0], decay=v[1], sustain=v[2], release=v[3])
    _ =>
      @graph.DspNode::sample_player(
        number=v[0],
        pitch=v[1],
        speed=v[2],
        begin=v[3],
        end=v[4],
      )
  }
}

///|
fn AuthoredNode::same(self : AuthoredNode, other : AuthoredNode) -> Bool {
  self.tag == other.tag &&
  self.inputs == other.inputs &&
  self.values
  .iter()
  .zip(other.values.iter())
  .all(pair => same_value(pair.0, pair.1))
}

///|
test "prop: nodes are equal exactly when their constructors, input names and values are" {
  @qc.quick_check_fn(
    fn(seed : Int32) {
      let gen = ChannelsGen(seed)
      let tag = gen.next(17)
      let a = AuthoredNode::random(gen, tag)
      let b = AuthoredNode::random(
        gen,
        if gen.next(4) == 0 {
          gen.next(17)
        } else {
          tag
        },
      )
      let (left, right) = (a.build(), b.build())
      left.inputs() == a.inputs &&
      right.inputs() == b.inputs &&
      (left == right) == a.same(b)
    },
    max_success=2000,
  )
}
