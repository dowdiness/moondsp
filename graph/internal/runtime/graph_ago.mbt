///|
/// The loops that go through an `Ago`.
priv struct AgoLoops {
  /// For each node, whether it is an `Ago` that hears itself.
  closes : FixedArray[Bool]
  /// Every parameter that a time of an `Ago` is calculated from.
  sets_time : FixedArray[Bool]
  /// Every `Ago` whose output reaches its input, in the order of the nodes.
  closing : Array[Int32]
  /// For each of them, the nodes that reach its input.
  heard : Array[FixedArray[Bool]]
  /// Whether all their times are known before the loops are computed.
  times_are_known : Bool
}

///|
/// `nodes` can be in any order.
fn AgoLoops::AgoLoops(nodes : Array[DspNode[Int32]]) -> AgoLoops {
  let count = nodes.length()
  let closes = FixedArray::make(count, false)
  let sets_time = FixedArray::make(count, false)
  let closing = []
  let heard = []
  let reached_from = (start : Int32) => {
    let reached = FixedArray::make(count, false)
    @model.mark_reachable(nodes, reached, start)
    reached
  }
  let time_reaches = []
  for index, node in nodes {
    guard node is Ago(input~, time~, ..) else { continue }
    let from_time = reached_from(time)
    for each in 0..<count {
      if from_time[each] && nodes[each] is Param(_) {
        sets_time[each] = true
      }
    }
    let from_input = reached_from(input)
    if from_input[index] {
      closes[index] = true
      closing.push(index)
      heard.push(from_input)
      time_reaches.push(from_time)
    }
  }
  let times_are_known = closing.all(ago => !time_reaches.any(time => time[ago]))
  { closes, sets_time, closing, heard, times_are_known, }
}

///|
/// An `Ago` that closes a loop, and the lanes of its time and its input.
priv struct AgoLoop {
  ago : @dsp.Ago
  time : Int32
  input : Int32
}

///|
/// A parameter that a host sets once a block goes to its new value in a straight
/// line during a block, as in steps it would click, or bend a pitch in steps. The first
/// value after a reset holds at once.
priv struct Glide {
  length : Int32
  /// A step that is larger than this holds at once. An `Ago` fades to it.
  longest : Double
  mut goal : Double
  mut now : Double
  mut step : Double
  mut left : Int32
  mut is_new : Bool
}

///|
fn Glide::Glide(value : Double, length : Int32, longest~ : Double) -> Glide {
  {
    length,
    longest,
    goal: value,
    now: value,
    step: 0.0,
    left: 0,
    is_new: true,
  }
}

///|
fn Glide::set(self : Glide, value : Double) -> Unit {
  self.goal = value
  if self.is_new || (value - self.now).abs() > self.longest {
    self.now = value
    self.left = 0
  } else {
    self.left = self.length
    self.step = (value - self.now) / self.length.to_double()
  }
}

///|
/// Forget the way that led to the present goal.
fn Glide::arrive(self : Glide) -> Unit {
  self.now = self.goal
  self.left = 0
  self.is_new = true
}

///|
fn Glide::run(
  self : Glide,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  self.is_new = false
  for i in from..<until {
    if self.left > 0 {
      self.left -= 1
      self.now = if self.left == 0 { self.goal } else { self.now + self.step }
    }
    output.set(i, Float::from_double(self.now))
  }
}
