///|
/// Reads controls on their clocks. There is one for each thread that plays, and it keeps
/// nothing of a score.
struct ControlReader {
  /// The moment on the clock that is entered last, and which side of a boundary it is on.
  time : Position
  mut side : BoundarySide
  /// The same moment, if nothing changed the order of time: `.rev` or `.loopCycle` around a
  /// step does not change how much of the step has gone by. Only a control that runs once
  /// has this, `entry` and an age.
  unturned : Position
  /// When the note started, or the member of the pattern that it is in.
  entry : Position
  /// How long ago that was. Its own clock goes at `age_rate_num / age_rate_den`.
  age : Position
  mut age_rate_num : Int64
  mut age_rate_den : Int64
  mut visits : Int32
  walk : RouteWalk
}

///|
pub fn control_reader() -> ControlReader {
  {
    time: Position(),
    side: After,
    unturned: Position(),
    entry: Position(),
    age: Position(),
    age_rate_num: 1L,
    age_rate_den: 1L,
    visits: 0,
    walk: RouteWalk(),
  }
}

///|
/// How far a ramp is that takes `den / num` cycles.
// Do not form the product of the age denominator and the path denominator.
fn ControlReader::ramp_progress(
  self : ControlReader,
  num : Int64,
  den : Int64,
) -> Double {
  let { age, .. } = self
  let speed = self.age_rate_num * num
  let length = self.age_rate_den * den
  if age.cycle < 0L || (age.cycle == 0L && age.num == 0L) {
    return 0.0
  }
  if age.cycle >= length {
    return 1.0
  }
  let rest = length - age.cycle * speed
  if rest <= 0L ||
    (rest < speed && compare_slot(age.num, speed, age.den, rest) >= 0) {
    return 1.0
  }
  // The exact comparisons above leave a value strictly inside the ramp.
  // Convert the ratio once, without rounding the elapsed cycles first.
  let grid = age.den.to_double()
  let elapsed = age.cycle.to_double() * grid + age.num.to_double()
  (elapsed * speed.to_double() / (grid * length.to_double())).min(1.0)
}

///|
/// Go from the clock outside of `clock` to the one that a control in it is read on. False if
/// that is in a branch of an `.every` that does not play now, or in a step of a sequence
/// that does not, unless it `rings_on`. Mirrors and branches do not change an age.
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
  let { time, side, unturned, entry, .. } = self
  let node = clock.node(image)
  match node.operation(image) {
    Every => {
      let branch = if clock.is_plain_branch(image) { 0 } else { 1 }
      return node.branch_in_cycle(image, time.cycle_at(side)) == branch
    }
    Sequence | Weighted | Turns | Euclid => {
      let step = clock.step(image)
      let place = node.place_beside_step(image, step, time, side)
      guard rings_on || place == 0 else { return false }
      node.enter_started_step(image, step, time, side)
      if is_one_shot {
        self.age_in_step(image, node, step)
      }
    }
    operation => {
      self.side = node.enter_operation(image, time, side)
      if is_one_shot {
        match operation {
          Fast => {
            ignore(node.enter_operation(image, unturned, After))
            ignore(node.enter_operation(image, entry, After))
            self.age_at_rate(image, node)
          }
          // The note started when it did, and what it plays comes later.
          Shift => {
            ignore(node.enter_operation(image, unturned, After))
            subtract(self.age, node.shift_num(image), node.shift_den(image))
          }
          _ => ()
        }
      }
    }
  }
  true
}

///|
/// Take the age to the clock of the step: what the step itself has played since the note
/// started. Outside of the step nothing had gone by there when it started.
fn ControlReader::age_in_step(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
  step : Int32,
) -> Unit {
  let { unturned, entry, .. } = self
  node.enter_started_step(image, step, unturned, After)
  let lap = node.lap_of(image, entry.cycle)
  let place = node.place_beside_step(image, step, entry, After)
  if place == 0 {
    node.enter_step(image, step, entry, lap~)
  } else {
    let laps = if place < 0 { lap } else { lap + 1L }
    entry.set_cycle(laps * node.cycles_in_step(image, step), 0L, 1L)
  }
  self.age.set_cycle(unturned.cycle - entry.cycle, unturned.num, unturned.den)
  subtract(self.age, entry.num, entry.den)
  self.age_rate_num = 1L
  self.age_rate_den = 1L
}

///|
/// Take `time` to the clock of the step. Before the step starts in this lap, the one of the
/// last lap can sound.
fn @layout.Node::enter_started_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  time : Position,
  side : BoundarySide,
) -> Unit {
  let lap = self.lap_of(image, time.cycle_at(side))
  let is_early = self.place_beside_step(image, step, time, side) < 0
  self.enter_step(image, step, time, lap=if is_early { lap - 1L } else { lap })
}

///|
/// Whether `time` is before `step` in its lap (-1), in it (0) or after it (1). `step_at`
/// has the same boundaries. It halves the steps, and this looks at one.
fn @layout.Node::place_beside_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  time : Position,
  side : BoundarySide,
) -> Int32 {
  let ends = self.step_ends(image)
  let total = ends.end(image, self.step_count(image) - 1)
  if self.operation(image) is Turns {
    let cycle = rotation(time.cycle_at(side), total.to_int64())
    return if cycle < ends.start(image, step).to_int64() {
      -1
    } else if cycle < ends.end(image, step).to_int64() {
      0
    } else {
      1
    }
  }
  if is_before(time, side, ends.start(image, step), total) {
    -1
  } else if is_before(time, side, ends.end(image, step), total) {
    0
  } else {
    1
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
/// Take `time` to the clock of the child in `step`. It is the step in `lap` that counts,
/// also for a time after it.
fn @layout.Node::enter_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  time : Position,
  lap~ : Int64,
) -> Unit {
  if self.operation(image) is Turns {
    let offset = self.turn_offset(image, step, lap)
    return change_rate(time, rate_num=1L, rate_den=1L, offset~)
  }
  let ends = self.step_ends(image)
  let start = ends.start(image, step)
  change_rate(
    time,
    rate_num=ends.end(image, self.step_count(image) - 1).to_int64(),
    rate_den=(ends.end(image, step) - start).to_int64(),
    offset=-start.to_int64(),
    anchor=lap,
  )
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
fn ControlReader::age_at_rate(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
) -> Unit {
  self.age_rate_num *= node.rate_num(image)
  self.age_rate_den *= node.rate_den(image)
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
    self.ramp_progress(rate_num, rate_den)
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
        let { side, age_rate_num, age_rate_den, .. } = self
        for i = node.child_count(image) - 1; i >= 0; i = i - 1 {
          time.set_cycle(cycle, num, den)
          self.side = side
          self.age_rate_num = age_rate_num
          self.age_rate_den = age_rate_den
          let value = self.value_of(image, node.child(image, i), is_one_shot~)
          if !value.is_absent() {
            return value
          }
        }
        return @control.ControlValue::absent()
      }
      Sequence | Weighted | Turns | Euclid => {
        let ends = node.step_ends(image)
        let count = node.step_count(image)
        let cycle = time.cycle_at(self.side)
        let step = if node.operation(image) is Turns {
          node.turn_in_cycle(image, cycle)
        } else {
          step_at(time, image, ends, count, self.side)
        }
        guard node.child_at_step(image, step) is Some(child) else {
          return @control.ControlValue::absent()
        }
        node.enter_step(image, step, time, lap=node.lap_of(image, cycle))
        continue child
      }
      Fast => {
        self.side = node.enter_operation(image, time, self.side)
        if is_one_shot {
          self.age_at_rate(image, node)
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
    self.age.copy_from(moment)
    self.entry.from_tick(entry_tick, ticks)
    self.unturned.copy_from(moment)
    if entry_tick != 0L {
      subtract(self.age, entry_tick, ticks)
    }
    self.age_rate_num = 1L
    self.age_rate_den = 1L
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
