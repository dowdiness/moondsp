///|
/// Which loops through an `Ago` could get louder at every turn.
///
/// Every node is given the most that it can move if the `Ago`s of one group move by 1 at
/// most, and nothing else does. What then goes into each `Ago` of the group is how loud
/// it can be a turn later. If all of them are below 1 after some turns, the group gets
/// weaker by itself. Whatever cannot be told counts as growing.
priv struct LoopGrowth {
  loops : AgoLoops
  nodes : Array[DspNode[Int32]]
  /// Each node after its inputs, but for those that close a loop.
  order : Array[Int32]
  feedback_edges : Array[(Int32, Int32, InputSlot)]
  /// All that a parameter of a node can be that has this value by itself.
  values : (Int32, NodeParam, Double) -> Array[Double]
  /// The numbers between which each node stays, whatever plays.
  ranges : FixedArray[@dsp.Range]
  /// The most that each can be in the turn that is computed.
  levels : FixedArray[Double]
}

///|
/// How many turns are tried where loops cross each other.
const MOST_TURNS : Int32 = 64

///|
fn LoopGrowth::LoopGrowth(
  loops : AgoLoops,
  nodes : Array[DspNode[Int32]],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> LoopGrowth {
  let count = nodes.length()
  let growth = LoopGrowth::{
    loops,
    nodes,
    order,
    feedback_edges,
    values,
    ranges: FixedArray::make(count, @dsp.Range::anything()),
    levels: FixedArray::make(count, 0.0),
  }
  for index in order {
    if !loops.closes[index] {
      growth.ranges[index] = growth.range_of(index)
    }
  }
  growth
}

///|
/// How far the parameter at `index` can go in a block without moving a time by more
/// than an `Ago` follows. More than that is a jump. Each is judged as if no other moved: two
/// that move one time together can go too far in a line, and the `Ago` fades then. Without limit if nobody knows how
/// much it moves a time, as steps in what moves are worse than a line in what jumps.
fn LoopGrowth::longest_glide(
  self : LoopGrowth,
  index : Int32,
  context : DspContext,
) -> Double {
  self.levels.fill(0.0)
  self.turn(Map([(index, 1.0)]), self.order, stands=true)
  let mut seconds = 0.0
  for node in self.nodes {
    if node is Ago(time~, ..) {
      seconds = seconds.max(self.levels[time])
    }
  }
  if seconds.is_inf() {
    seconds
  } else {
    @dsp.Ago::longest_move(context) / seconds
  }
}

///|
/// For each node, whether it is an `Ago` in a loop that could grow.
fn LoopGrowth::growing(self : LoopGrowth) -> FixedArray[Bool] {
  let { loops, .. } = self
  let growing = FixedArray::make(self.nodes.length(), false)
  let judged = FixedArray::make(self.nodes.length(), false)
  for i, index in loops.closing {
    guard !judged[index] else { continue }
    // Those that hear each other.
    let group = [
      for j, other in loops.closing if loops.heard[i][other] &&
      loops.heard[j][index] => other
    ]
    let grows = self.grows(group, loops.heard[i])
    for each in group {
      judged[each] = true
      growing[each] = grows
    }
  }
  growing
}

///|
/// 0 times anything is 0, also where nobody knows how much that is.
fn times(a : Double, b : Double) -> Double {
  if a == 0.0 || b == 0.0 {
    0.0
  } else {
    a * b
  }
}

///|
/// Where `param` of the node at `index` can be.
fn LoopGrowth::range_of_param(
  self : LoopGrowth,
  index : Int32,
  param : NodeParam,
  own : Double,
) -> @dsp.Range {
  @dsp.Range::of((self.values)(index, param, own))
}

///|
/// Whether the node at `index` is always the same.
fn LoopGrowth::stands(self : LoopGrowth, index : Int32) -> Bool {
  match self.nodes[index] {
    Constant(value=own) | Param(default=own) =>
      (self.values)(index, Value, own).all(value => value == own)
    _ => false
  }
}

///|
fn LoopGrowth::range_of(self : LoopGrowth, index : Int32) -> @dsp.Range {
  let { ranges, .. } = self
  match self.nodes[index] {
    Oscillator(_) | Noise(_) => @dsp.Range(-1.0, 1.0)
    Adsr(_) | Decay(_) | Shape(_) => @dsp.Range(0.0, 1.0)
    Ago(input~, ..) => ranges[input].or_silence()
    SampleHold(input~, ..) | Output(input~) => ranges[input]
    Mix(left~, right~) => ranges[left] + ranges[right]
    Mul(left~, right~) => ranges[left] * ranges[right]
    Calculate(left~, right~, calculation~) =>
      calculation.range(ranges[left], ranges[right])
    Constant(value=own) | Param(default=own) =>
      self.range_of_param(index, Value, own)
    Gain(input~, envelope~, amount~) => {
      let range = ranges[input] * self.range_of_param(index, Gain, amount)
      envelope.map_or(range, node => range * ranges[node])
    }
    Clip(input~, threshold~) => {
      let threshold = self
        .range_of_param(index, Threshold, threshold)
        .max(@dsp.Range::only(0.0))
      ranges[input].max(threshold * @dsp.Range::only(-1.0)).min(threshold)
    }
    Waveshape(input~, curve~, amount~) => {
      let most = curve.most_level(
        ranges[input].size(),
        amount=ranges[amount].most,
      )
      @dsp.Range(-most, most)
    }
    _ => @dsp.Range::anything()
  }
}

///|
/// Compute the levels of the nodes at `around`, in this order, if each `Ago` of a group
/// gives what `given` says. `stands` is whether nothing in its loops moves.
fn LoopGrowth::turn(
  self : LoopGrowth,
  given : Map[Int32, Double],
  around : Array[Int32],
  stands~ : Bool,
) -> Unit {
  for index in around {
    self.levels[index] = match given.get(index) {
      Some(level) => level
      None => self.level_of(index, stands~)
    }
  }
}

///|
fn LoopGrowth::level_of(
  self : LoopGrowth,
  index : Int32,
  stands~ : Bool,
) -> Double {
  let { levels, ranges, .. } = self
  let node = self.nodes[index]
  let mut is_reached = false
  node.each_input((_, input) => is_reached = is_reached || levels[input] > 0.0)
  guard is_reached else { return 0.0 }
  let product = (a : Int32, b : Int32) => {
    if levels[b] == 0.0 {
      times(levels[a], ranges[b].size())
    } else if levels[a] == 0.0 {
      times(levels[b], ranges[a].size())
    } else {
      @double.infinity
    }
  }
  match node {
    Output(input~) => levels[input]
    Mix(left~, right~) => levels[left] + levels[right]
    Mul(left~, right~) => product(left, right)
    Calculate(left~, right~, calculation=Divide) =>
      if levels[right] == 0.0 {
        levels[left] / ranges[right].nearest().max(@dsp.LEAST_DIVISOR)
      } else {
        @double.infinity
      }
    // At each sample it moves no more than one of them. If they move at different times, a
    // filter can add that up, but no more than it does with this.
    Calculate(left~, right~, calculation=Max | Min) =>
      (levels[left] * levels[left] + levels[right] * levels[right]).sqrt()
    // Whatever the time or the rate is, nothing comes out louder than it went in.
    Ago(input~, ..) | SampleHold(input~, ..) => levels[input]
    Gain(input~, envelope~, amount~) =>
      times(
        match envelope {
          None => levels[input]
          Some(envelope) => product(input, envelope)
        },
        self.range_of_param(index, Gain, amount).size(),
      )
    Clip(input~, ..) => levels[input]
    // An amount that the loop itself moves can do anything.
    Waveshape(input~, curve~, amount~) if levels[amount] == 0.0 =>
      times(levels[input], curve.most_gain(ranges[amount].most))
    // What moves can shift a pitch, or let out what the filter has kept. A single
    // sample can then be far louder than those that went in.
    Filter(input~, cutoff~, mode~, q~) if stands && levels[cutoff] == 0.0 =>
      times(levels[input], loudest_pitch(mode, (self.values)(index, Q, q)))
    _ => @double.infinity
  }
}

///|
/// `before` are the nodes that `group` hears.
fn LoopGrowth::grows(
  self : LoopGrowth,
  group : Array[Int32],
  before : FixedArray[Bool],
) -> Bool {
  let input_of = index => {
    guard self.nodes[index] is Ago(input~, ..) else { abort("an `Ago`") }
    input
  }
  let mut given = Map::from_array(group.map(index => (index, 1.0)))
  self.levels.fill(0.0)
  let heard = self.order.filter(index => {
    given.contains(index) || (before[index] && !self.loops.closes[index])
  })
  self.turn(given, heard, stands=true)
  // Later turns need only what is in the loops.
  let around = heard.filter(index => self.levels[index] > 0.0)
  for edge in self.feedback_edges {
    // A loop of the other kind takes part.
    if self.levels[edge.0] > 0.0 {
      return true
    }
  }
  let stands = around.all(index => {
    match self.nodes[index] {
      Filter(cutoff=pace, ..) | Ago(time=pace, ..) => self.stands(pace)
      // A click that is held is a long one, and makes a filter ring louder.
      SampleHold(_) => false
      _ => true
    }
  })
  for _ in 0..<MOST_TURNS {
    self.turn(given, around, stands~)
    let next = group.map(index => (index, self.levels[input_of(index)]))
    if next.all(each => each.1 < 1.0) {
      return false
    }
    if next.all(each => each.1 >= 1.0) {
      return true
    }
    given = Map::from_array(next)
  }
  true
}

///|
/// The most by which a filter that stands makes a pitch louder, with any of these.
fn loudest_pitch(mode : @dsp.FilterMode, resonances : Array[Double]) -> Double {
  if mode is BandPass {
    1.0
  } else {
    greatest(resonances.map(resonance_peak))
  }
}

///|
fn greatest(values : Array[Double]) -> Double {
  values.iter().fold(init=0.0, (x, y) => x.max(y))
}

///|
/// How much louder a filter makes the pitch that it makes loudest, at least 1. In a loop
/// where nothing moves, no pitch gets louder than by this.
fn resonance_peak(q : Double) -> Double {
  if q * q <= 0.5 {
    1.0
  } else {
    q / (1.0 - 1.0 / (4.0 * q * q)).sqrt()
  }
}
