///|
/// What a node has to do with a time of an `Ago`.
priv enum TimeRole {
  Nothing
  /// A parameter that such a time is calculated from.
  SetsTime
  /// An `Ago` that hears itself.
  Loops
}

///|
/// The loops that go through an `Ago`.
priv struct AgoLoops {
  roles : FixedArray[TimeRole]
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
  let roles = FixedArray::make(count, TimeRole::Nothing)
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
        roles[each] = SetsTime
      }
    }
    let from_input = reached_from(input)
    if from_input[index] {
      roles[index] = Loops
      closing.push(index)
      heard.push(from_input)
      time_reaches.push(from_time)
    }
  }
  let times_are_known = closing.all(ago => !time_reaches.any(time => time[ago]))
  { roles, closing, heard, times_are_known, }
}

///|
fn AgoLoops::closes(self : AgoLoops, index : Int32) -> Bool {
  self.roles[index] is Loops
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
/// line during a block. In steps it would bend a pitch in steps. The first value
/// after a reset holds at once.
priv struct TimeLine {
  length : Int32
  mut goal : Double
  mut now : Double
  mut step : Double
  mut left : Int32
  mut is_new : Bool
}

///|
fn TimeLine::TimeLine(value : Double, length : Int32) -> TimeLine {
  { length, goal: value, now: value, step: 0.0, left: 0, is_new: true, }
}

///|
fn TimeLine::set(self : TimeLine, value : Double) -> Unit {
  self.goal = value
  if self.is_new {
    self.now = value
  } else {
    self.left = self.length
    self.step = (value - self.now) / self.length.to_double()
  }
}

///|
/// Forget the way that led to the present goal.
fn TimeLine::arrive(self : TimeLine) -> Unit {
  self.now = self.goal
  self.left = 0
  self.is_new = true
}

///|
fn TimeLine::run(
  self : TimeLine,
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
