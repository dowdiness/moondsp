///|
/// Reads controls on their clocks. There is one for each thread that plays, and it keeps
/// nothing of a score.
struct ControlReader {
  /// The moment on the clock that is entered last. It has its progress only for a control
  /// that runs once.
  moment : Moment
  mut visits : Int32
  walk : RouteWalk
}

///|
pub fn control_reader() -> ControlReader {
  { moment: Moment(), visits: 0, walk: RouteWalk(), }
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
  rings_on~ : Bool,
) -> Bool {
  if !clock.exists() {
    return true
  }
  self.visits += 1
  guard self.enter_clock(image, clock.outward(image), rings_on~) else {
    return false
  }
  let { moment, .. } = self
  let node = clock.node(image)
  match node.operation(image) {
    Every => {
      let branch = if clock.is_plain_branch(image) { 0 } else { 1 }
      return node.branch_in_cycle(image, moment.cycle()) == branch
    }
    Sequence | Weighted | Turns | Euclid =>
      return self.enter_step(image, node, clock.step(image), rings_on~)
    _ => self.enter_operation(image, node)
  }
  true
}

///|
/// Go to the clock of the child in `step`. False if that does not play, unless it `rings_on`.
fn ControlReader::enter_step(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
  step : Int32,
  rings_on~ : Bool,
) -> Bool {
  let { moment, .. } = self
  let ends = node.step_ends(image)
  let start = ends.start(image, step).to_int64()
  let end = ends.end(image, step).to_int64()
  let total = ends.end(image, node.step_count(image) - 1).to_int64()
  let by_cycles = node.operation(image) is Turns
  guard rings_on || moment.is_in_step(start~, end~, total~, by_cycles~) else {
    return false
  }
  admitted(moment.try_enter_step(start~, end~, total~, by_cycles~))
  true
}

///|
/// Go to the clock of the one child of `node`.
fn ControlReader::enter_operation(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
) -> Unit {
  let { moment, .. } = self
  match node.operation(image) {
    Fast =>
      admitted(
        moment.try_change_rate(
          rate_num=node.rate_num(image),
          rate_den=node.rate_den(image),
        ),
      )
    Shift =>
      admitted(moment.try_delay(node.shift_num(image), node.shift_den(image)))
    Rev => admitted(moment.try_mirror())
    Iter => {
      let pieces = node.iter_pieces(image)
      admitted(moment.try_move(rotation(moment.cycle(), pieces), pieces~))
    }
    LoopCycle => {
      let offset = loop_offset(
        moment.cycle(),
        node.loop_start(image),
        node.loop_length(image),
      )
      admitted(moment.try_move(offset, pieces=1L))
    }
    Scramble => {
      let slots = node.scramble_slots(image)
      let slot = uniform_slot_index(moment.time, slots, moment.side)
      let offset = node.scramble_offset(image, moment.cycle(), slot)
      admitted(moment.try_move(offset, pieces=slots.to_int64()))
    }
    _ => abort("not an operation on time")
  }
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
  let { time, side, progress, entry, .. } = self.moment
  let value = if shape == @layout.RAMP {
    let elapsed = progress.since(entry)
    (elapsed * rate_num.to_double() / rate_den.to_double()).min(1.0)
  } else {
    change_rate(time, rate_num~, rate_den~)
    periodic_value(shape, time.num, time.den, side)
  }
  @control.interpolate(
    signal.signal_low(image),
    signal.signal_high(image),
    value,
  )
}

///|
/// What `provider` gives at the moment. All but a stack choose one child, so only a stack
/// keeps the time for the next child.
fn ControlReader::value_of(
  self : ControlReader,
  image : ScoreImage,
  provider : Node,
) -> @control.ControlValue {
  let { moment, .. } = self
  for node = provider {
    self.visits += 1
    match node.operation(image) {
      Silence => return @control.ControlValue::absent()
      Number => return @control.ControlValue(node.number(image))
      Signal => return @control.ControlValue(self.signal_value(image, node))
      Stack => {
        let { time, side, progress, entry, .. } = moment
        let { cycle, num, den, } = time
        let { cycle: come, num: come_num, den: come_den, } = progress
        let { cycle: began, num: began_num, den: began_den, } = entry
        for i = node.child_count(image) - 1; i >= 0; i = i - 1 {
          time.set_cycle(cycle, num, den)
          moment.side = side
          progress.set_cycle(come, come_num, come_den)
          entry.set_cycle(began, began_num, began_den)
          let value = self.value_of(image, node.child(image, i))
          if !value.is_absent() {
            return value
          }
        }
        return @control.ControlValue::absent()
      }
      Sequence | Weighted | Turns | Euclid => {
        let step = node.step_playing(image, moment)
        guard node.child_at_step(image, step) is Some(child) else {
          return @control.ControlValue::absent()
        }
        ignore(self.enter_step(image, node, step, rings_on=true))
        continue child
      }
      Fast | Rev => {
        self.enter_operation(image, node)
        continue node.child(image, 0)
      }
      _ => abort("not a pattern of values")
    }
  }
}

///|
/// What `control` is at `moment`, on the clock of the section, for a note of a pattern
/// that has played since `entry_tick`.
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
  self.moment.start(moment, After, has_progress=is_one_shot)
  if is_one_shot {
    // In a song the moment is already since the start of the section, and the tick is 0.
    self.moment.entry.from_tick(entry_tick, ticks)
  }
  guard self.enter_clock(image, clock, rings_on=true) else {
    return @control.ControlValue::absent()
  }
  if control.has_provider(image) {
    self.value_of(image, control.provider(image))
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
