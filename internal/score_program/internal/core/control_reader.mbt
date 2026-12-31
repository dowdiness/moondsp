///|
/// Reads controls on their clocks. There is one for each thread that plays, and it keeps
/// nothing of a score.
struct ControlReader {
  /// The moment on the clock that is entered last, and which side of a boundary it is on.
  time : Position
  mut side : BoundarySide
  /// How far the note has come: the same moment, but no `.rev`, `.loopCycle` or the like
  /// changed the order in which its cycles come. Only a control that runs once has it.
  progress : Position
  /// Where `progress` was when the note started, or the member of the pattern that it is in.
  entry : Position
  mut visits : Int32
  walk : RouteWalk
}

///|
pub fn control_reader() -> ControlReader {
  {
    time: Position(),
    side: After,
    progress: Position(),
    entry: Position(),
    visits: 0,
    walk: RouteWalk(),
  }
}

///|
/// Go from the clock outside of `clock` to the one that a control in it is read on. False if
/// that is in a branch of an `.every` that does not play now, or in a step of a sequence
/// that does not, unless it `rings_on`.
///
/// A note can sound for longer than its step. For it the clock of the step goes on past the
/// end, into the cycle that comes next there: the note is changed as it would be if the step
/// played alone. So a value that is fixed never changes, and nothing jumps when the step
/// ends. A note that sounds until its step comes again is then read where the step is.
///
/// An `.every` is not like this. Its branches play the same cycles of one clock, and so
/// a control in one has no value for a note that sounds on in the other.
fn ControlReader::enter_clock(
  self : ControlReader,
  image : ScoreImage,
  clock : ClockStep,
  is_one_shot~ : Bool,
  rings_on~ : Bool,
) -> Bool {
  if !clock.exists() {
    return true
  }
  self.visits += 1
  guard self.enter_clock(image, clock.outward(image), is_one_shot~, rings_on~) else {
    return false
  }
  let { time, side, progress, entry, .. } = self
  let node = clock.node(image)
  match node.operation(image) {
    Every => {
      let branch = if clock.is_plain_branch(image) { 0 } else { 1 }
      return node.branch_in_cycle(image, time.cycle_at(side)) == branch
    }
    Sequence | Weighted | Turns | Euclid => {
      let step = clock.step(image)
      guard rings_on || node.is_in_step(image, step, time, side) else {
        return false
      }
      self.enter_step(image, node, step, is_one_shot~)
    }
    operation => {
      self.side = node.enter_operation(image, time, side)
      if is_one_shot {
        // The note started when it did, also if what it plays is shifted.
        if operation is (Fast | Shift) {
          ignore(node.enter_operation(image, progress, After))
        }
        if operation is Fast {
          ignore(node.enter_operation(image, entry, After))
        }
      }
    }
  }
  true
}

///|
/// Go to the clock of the child in `step`.
///
/// In a mirrored cycle the steps come in the other order, each one mirrored: so there the
/// time is mirrored first, and again on the clock of the step.
fn ControlReader::enter_step(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
  step : Int32,
  is_one_shot~ : Bool,
) -> Unit {
  let { time, progress, entry, .. } = self
  let is_mirrored = self.side is Before
  if is_mirrored {
    mirror(time, anchor=time.cycle_at(Before))
  }
  let cycle = time.cycle
  ignore(node.enter_step(image, step, time, is_mirrored~))
  if is_one_shot {
    // In each cycle outside the step comes as far as is heard, whichever cycle that is of.
    let further = node.cycle_in_step(image, step, progress.cycle) -
      node.cycle_in_step(image, step, cycle)
    progress.set_cycle(time.cycle + further, time.num, time.den)
    // What starts after a turn has all of the next one before it.
    let turn_ends = node.enter_step(image, step, entry, is_mirrored~)
    if entry.cycle >= turn_ends {
      entry.set_cycle(turn_ends, 0L, 1L)
    }
  }
  if is_mirrored {
    mirror(time, anchor=time.cycle)
  }
}

///|
fn @layout.Node::is_in_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  time : Position,
  side : BoundarySide,
) -> Bool {
  if self.operation(image) is Turns {
    self.turn_in_cycle(image, time.cycle_at(side)) == step
  } else {
    let ends = self.step_ends(image)
    let total = ends.end(image, self.step_count(image) - 1)
    !is_before(time, side, ends.start(image, step), total) &&
    is_before(time, side, ends.end(image, step), total)
  }
}

///|
/// Whether `time` is before `bound / total` in its cycle.
fn is_before(
  time : Position,
  side : BoundarySide,
  bound : Int32,
  total : Int32,
) -> Bool {
  let order = compare_slot(
    time.phase_at(side),
    total.to_int64(),
    time.den,
    bound.to_int64(),
  )
  order < 0 || (side is Before && order == 0)
}

///|
/// Take `time` to the clock of the child in `step`, and give the cycle there with which this
/// turn of the step ends. The step that started last counts, also for a time after it.
fn @layout.Node::enter_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  time : Position,
  is_mirrored~ : Bool,
) -> Int64 {
  if self.operation(image) is Turns {
    let turn = self.turn(image, step)
    let ends = (turn.count(time.cycle) + 1L) * (turn.end - turn.start)
    time.set_cycle(turn.own_cycle(time.cycle), time.num, time.den)
    return ends
  }
  let ends = self.step_ends(image)
  let total = ends.end(image, self.step_count(image) - 1)
  let start = ends.start(image, step)
  let end = ends.end(image, step)
  let weight = end - start
  let start = if is_mirrored { total - end } else { start }
  let lap = if is_before(time, After, start, total) {
    time.cycle - 1L
  } else {
    time.cycle
  }
  change_rate(
    time,
    rate_num=total.to_int64(),
    rate_den=weight.to_int64(),
    offset=-start.to_int64(),
    anchor=lap,
  )
  lap + 1L
}

///|
/// Take `time` to the clock of the child, and give the side of a boundary that it is on
/// there.
fn @layout.Node::enter_operation(
  self : @layout.Node,
  image : ScoreImage,
  time : Position,
  side : BoundarySide,
) -> BoundarySide {
  match self.operation(image) {
    Fast =>
      change_rate(
        time,
        rate_num=self.rate_num(image),
        rate_den=self.rate_den(image),
      )
    Rev => {
      mirror(time, anchor=time.cycle_at(side))
      return side.flipped()
    }
    Shift => subtract(time, self.shift_num(image), self.shift_den(image))
    Iter => {
      let cycle = time.cycle_at(side)
      let pieces = self.iter_pieces(image)
      change_rate(
        time,
        rate_num=pieces,
        rate_den=pieces,
        offset=rotation(cycle, pieces),
        anchor=cycle,
      )
    }
    LoopCycle => {
      let cycle = time.cycle_at(side)
      change_rate(
        time,
        rate_num=1L,
        rate_den=1L,
        offset=loop_offset(
          cycle,
          self.loop_start(image),
          self.loop_length(image),
        ),
        anchor=cycle,
      )
    }
    Scramble => {
      let cycle = time.cycle_at(side)
      let slots = self.scramble_slots(image)
      let slot = uniform_slot_index(time, slots, side)
      change_rate(
        time,
        rate_num=slots.to_int64(),
        rate_den=slots.to_int64(),
        offset=self.scramble_offset(image, cycle, slot),
        anchor=cycle,
      )
    }
    _ => abort("not an operation on time")
  }
  side
}

///|
/// Sample one periodic shape on the exact phase grid. Resolve jumps
/// before conversion to Double, including the previous side of a mirror.
pub fn periodic_value(
  shape : Int32,
  num : Int64,
  den : Int64,
  side : BoundarySide,
) -> Double {
  if shape == @layout.SQUARE {
    if side is Before && num == 0L {
      return 1.0
    }
    return if num < den - num || (side is Before && num == den - num) {
      0.0
    } else {
      1.0
    }
  }
  let phase = num.to_double() / den.to_double()
  match shape {
    @layout.SAW => if side is Before && num == 0L { 1.0 } else { phase }
    @layout.ISAW => if side is Before && num == 0L { 0.0 } else { 1.0 - phase }
    @layout.SINE => 0.5 + 0.5 * @trig.sine_of_turns(phase)
    @layout.COSINE => 0.5 + 0.5 * @trig.cosine_of_turns(phase)
    @layout.TRI => if phase < 0.5 { 2.0 * phase } else { 2.0 - 2.0 * phase }
    _ => abort("invalid periodic shape")
  }
}

///|
fn ControlReader::signal_value(
  self : ControlReader,
  image : ScoreImage,
  signal : Node,
) -> Double {
  let shape = signal.signal_shape(image)
  let rate_num = signal.signal_rate_num(image)
  let rate_den = signal.signal_rate_den(image)
  let { time, .. } = self
  let progress = if shape == @layout.RAMP {
    let elapsed = self.progress.since(self.entry)
    (elapsed * rate_num.to_double() / rate_den.to_double()).min(1.0)
  } else {
    change_rate(time, rate_num~, rate_den~)
    periodic_value(shape, time.num, time.den, self.side)
  }
  @control.interpolate(
    signal.signal_low(image),
    signal.signal_high(image),
    progress,
  )
}

///|
/// What `provider` gives at the moment. All but a stack choose one child, so only a stack
/// keeps the time for the next child.
fn ControlReader::value_of(
  self : ControlReader,
  image : ScoreImage,
  provider : Node,
  is_one_shot~ : Bool,
) -> @control.ControlValue {
  let { time, .. } = self
  for node = provider {
    self.visits += 1
    match node.operation(image) {
      Silence => return @control.ControlValue::absent()
      Number => return @control.ControlValue(node.number(image))
      Signal => return @control.ControlValue(self.signal_value(image, node))
      Stack => {
        let { cycle, num, den, } = time
        let { side, progress, entry, .. } = self
        let progress = (progress.cycle, progress.num, progress.den)
        let entry = (entry.cycle, entry.num, entry.den)
        for i = node.child_count(image) - 1; i >= 0; i = i - 1 {
          time.set_cycle(cycle, num, den)
          self.side = side
          if is_one_shot {
            self.progress.set_cycle(progress.0, progress.1, progress.2)
            self.entry.set_cycle(entry.0, entry.1, entry.2)
          }
          let value = self.value_of(image, node.child(image, i), is_one_shot~)
          if !value.is_absent() {
            return value
          }
        }
        return @control.ControlValue::absent()
      }
      Sequence | Weighted | Turns | Euclid => {
        let step = node.step_playing(image, time, self.side)
        guard node.child_at_step(image, step) is Some(child) else {
          return @control.ControlValue::absent()
        }
        self.enter_step(image, node, step, is_one_shot~)
        continue child
      }
      Fast => {
        self.side = node.enter_operation(image, time, self.side)
        if is_one_shot {
          ignore(node.enter_operation(image, self.progress, After))
          ignore(node.enter_operation(image, self.entry, After))
        }
        continue node.child(image, 0)
      }
      Rev => {
        self.side = node.enter_operation(image, time, self.side)
        continue node.child(image, 0)
      }
      _ => abort("not a pattern of values")
    }
  }
}

///|
/// What `control` is at `moment`, on the clock of the section, for a note that has played
/// since `entry_tick`.
fn ControlReader::read_control(
  self : ControlReader,
  image : ScoreImage,
  control : Node,
  clock : ClockStep,
  moment : Position,
  entry_tick : Int64,
  ticks : Int64,
) -> @control.ControlValue {
  let is_one_shot = control.is_one_shot(image)
  self.time.copy_from(moment)
  self.side = After
  if is_one_shot {
    // In a song the moment is already since the start of the section, and the tick is 0.
    self.progress.copy_from(moment)
    self.entry.from_tick(entry_tick, ticks)
  }
  guard self.enter_clock(image, clock, is_one_shot~, rings_on=true) else {
    return @control.ControlValue::absent()
  }
  if control.has_provider(image) {
    self.value_of(image, control.provider(image), is_one_shot~)
  } else {
    @control.ControlValue(control.fixed_value(image))
  }
}

///|
/// Read the controls of a route from `innermost` out into `values`, at `moment`. A note, a
/// note that sounds and an effect all go through this.
fn ControlReader::read_route(
  self : ControlReader,
  image : ScoreImage,
  innermost : RouteStep,
  reading : RouteReading,
  moment : Position,
  entry_tick : Int64,
  ticks : Int64,
  schema : Schema,
  wanted : ControlSet,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  let { walk, .. } = self
  walk.begin(innermost, reading)
  while walk.next(image, schema, wanted) is Some(slot) {
    let { step, key, .. } = walk
    let outer = self.read_control(
      image,
      step.control(image),
      step.clock(image),
      moment,
      entry_tick,
      ticks,
    )
    if !outer.is_absent() {
      values[slot] = @control.Control::apply_encoded(
        key,
        current=values[slot],
        outer~,
      )
    }
  }
  self.visits += walk.steps
}
