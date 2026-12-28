///|
/// Which loops through an `Ago` could get louder at every turn.
///
/// Every node is given the most that it can be if the `Ago`s of one group give 1 at
/// most, and nothing else sounds. What then goes into each `Ago` of the group is how loud
/// it can be a turn later. If all of them are below 1 after some turns, the group gets
/// weaker by itself. Whatever cannot be told counts as growing.
priv struct LoopGrowth {
  loops : AgoLoops
  nodes : Array[DspNode[Int32]]
  /// Each node after its inputs, but for those that close a loop.
  order : Array[Int32]
  feedback_edges : Array[(Int32, Int32, InputSlot)]
  /// Whether a host can change a value of the node.
  is_set : (Int32) -> Bool
  /// The most that each node can be, whatever plays.
  most : FixedArray[Double]
  /// The most that each can be in the turn that is computed.
  levels : FixedArray[Double]
}

///|
/// How many turns are tried where loops cross each other.
const MOST_TURNS : Int32 = 64

///|
/// For each node, whether it is an `Ago` in a loop that could grow.
fn AgoLoops::growing(
  self : AgoLoops,
  nodes : Array[DspNode[Int32]],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
  is_set : (Int32) -> Bool,
) -> FixedArray[Bool] {
  let count = nodes.length()
  let growing = FixedArray::make(count, false)
  guard !self.closing.is_empty() else { return growing }
  let growth = LoopGrowth::{
    loops: self,
    nodes,
    order,
    feedback_edges,
    is_set,
    most: FixedArray::make(count, @double.infinity),
    levels: FixedArray::make(count, 0.0),
  }
  for index in order {
    growth.most[index] = if self.closes(index) {
      @double.infinity
    } else {
      growth.most_of(index)
    }
  }
  let judged = FixedArray::make(count, false)
  for i, index in self.closing {
    guard !judged[index] else { continue }
    // Those that hear each other.
    let group = [
      for j, other in self.closing if self.heard[i][other] &&
      self.heard[j][index] => other
    ]
    let grows = growth.grows(group, self.heard[i])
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
fn LoopGrowth::most_of(self : LoopGrowth, index : Int32) -> Double {
  let { most, .. } = self
  match self.nodes[index] {
    Oscillator(_) | Noise(_) | Adsr(_) | Decay(_) | Shape(_) => 1.0
    Ago(input~, ..) | Output(input~) => most[input]
    Mix(left~, right~) => most[left] + most[right]
    Mul(left~, right~) => times(most[left], most[right])
    _ if (self.is_set)(index) => @double.infinity
    Constant(value~) => value.abs()
    Gain(input~, envelope~, amount~) =>
      times(
        times(most[input], amount.abs()),
        envelope.map_or(1.0, node => most[node]),
      )
    Clip(input~, threshold~) => most[input].min(threshold)
    _ => @double.infinity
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
  let { levels, most, .. } = self
  let node = self.nodes[index]
  let mut is_reached = false
  node.each_input((_, input) => is_reached = is_reached || levels[input] > 0.0)
  guard is_reached else { return 0.0 }
  let product = (a : Int32, b : Int32) => {
    if levels[b] == 0.0 {
      times(levels[a], most[b])
    } else if levels[a] == 0.0 {
      times(levels[b], most[a])
    } else {
      @double.infinity
    }
  }
  match node {
    Output(input~) => levels[input]
    Mix(left~, right~) => levels[left] + levels[right]
    Mul(left~, right~) => product(left, right)
    // Whatever its time is, nothing comes out louder than it went in.
    Ago(input~, ..) => levels[input]
    _ if (self.is_set)(index) => @double.infinity
    Gain(input~, envelope=None, amount~) => times(levels[input], amount.abs())
    Gain(input~, envelope=Some(envelope), amount~) =>
      times(product(input, envelope), amount.abs())
    Clip(input~, ..) => levels[input]
    // What moves can shift a pitch, or let out what the filter has kept. A single
    // sample can then be far louder than those that went in.
    Filter(input~, cutoff~, mode~, q~) if stands && levels[cutoff] == 0.0 =>
      times(
        levels[input],
        // A band-pass gives its loudest pitch as it is.
        if mode is BandPass {
          1.0
        } else {
          resonance_peak(q)
        },
      )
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
    given.contains(index) || (before[index] && !self.loops.closes(index))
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
      Filter(cutoff=pace, ..) | Ago(time=pace, ..) =>
        self.nodes[pace] is Constant(_) && !(self.is_set)(pace)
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
/// How much louder a filter makes the pitch that it makes loudest, at least 1. In a loop
/// where nothing moves, no pitch gets louder than by this.
fn resonance_peak(q : Double) -> Double {
  if q * q <= 0.5 {
    1.0
  } else {
    q / (1.0 - 1.0 / (4.0 * q * q)).sqrt()
  }
}
