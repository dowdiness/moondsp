///|
/// Reads controls on their clocks. There is one for each thread that plays, and it keeps
/// nothing of a score.
struct ControlReader {
  /// The moment on the clock that is entered last, and which side of a boundary it is on.
  time : Position
  mut side : BoundarySide
  /// How long ago the note started, or the member of the pattern that it is in. Its own
  /// clock goes at `age_rate_num / age_rate_den`.
  age : Position
  mut age_rate_num : Int64
  mut age_rate_den : Int64
  mut visits : Int32
}

///|
pub fn control_reader() -> ControlReader {
  {
    time: Position(),
    side: After,
    age: Position(),
    age_rate_num: 1L,
    age_rate_den: 1L,
    visits: 0,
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
/// that is in a branch of an `.every` that does not play now. Mirrors and branches do not
/// change an age.
fn ControlReader::enter_clock(
  self : ControlReader,
  image : ScoreImage,
  clock : ClockStep,
  is_one_shot~ : Bool,
) -> Bool {
  if !clock.exists() {
    return true
  }
  self.visits += 1
  guard self.enter_clock(image, clock.outward(image), is_one_shot~) else {
    return false
  }
  let { time, .. } = self
  let node = clock.node(image)
  match node.operation(image) {
    Fast | Slow => self.enter_rate(image, node, is_one_shot~)
    Rev => self.enter_mirror()
    Shift => {
      let num = node.shift_num(image)
      let den = node.shift_den(image)
      subtract(time, num, den)
      if is_one_shot {
        subtract(self.age, num, den)
      }
    }
    Iter => {
      let cycle = time.cycle_at(self.side)
      let pieces = node.iter_pieces(image)
      change_rate(
        time,
        rate_num=pieces,
        rate_den=pieces,
        offset=rotation(cycle, pieces),
        anchor=cycle,
      )
    }
    LoopCycle => {
      let cycle = time.cycle_at(self.side)
      change_rate(
        time,
        rate_num=1L,
        rate_den=1L,
        offset=loop_offset(
          cycle,
          node.loop_start(image),
          node.loop_length(image),
        ),
        anchor=cycle,
      )
    }
    Scramble => {
      let cycle = time.cycle_at(self.side)
      let slots = node.scramble_slots(image)
      let slot = uniform_slot_index(time, slots, self.side)
      change_rate(
        time,
        rate_num=slots.to_int64(),
        rate_den=slots.to_int64(),
        offset=node.scramble_offset(image, cycle, slot),
        anchor=cycle,
      )
    }
    Every => {
      let branch = if clock.is_plain_branch(image) { 0 } else { 1 }
      return node.branch_in_cycle(image, time.cycle_at(self.side)) == branch
    }
    _ => abort("not an operation on time")
  }
  true
}

///|
fn ControlReader::enter_rate(
  self : ControlReader,
  image : ScoreImage,
  node : Node,
  is_one_shot~ : Bool,
) -> Unit {
  let rate_num = node.rate_num(image)
  let rate_den = node.rate_den(image)
  change_rate(self.time, rate_num~, rate_den~)
  if is_one_shot {
    self.age_rate_num *= rate_num
    self.age_rate_den *= rate_den
  }
}

///|
fn ControlReader::enter_mirror(self : ControlReader) -> Unit {
  mirror(self.time, anchor=self.time.cycle_at(self.side))
  self.side = self.side.flipped()
}

///|
// The numbers by which a score has the shapes of signals. A ramp rises once.

///|
pub const RAMP = 0

///|
pub const SINE = 1

///|
pub const COSINE = 2

///|
pub const SAW = 3

///|
pub const ISAW = 4

///|
pub const TRI = 5

///|
pub const SQUARE = 6

///|
/// Sample one periodic shape on the exact phase grid. Resolve jumps
/// before conversion to Double, including the previous side of a mirror.
pub fn periodic_value(
  shape : Int32,
  num : Int64,
  den : Int64,
  side : BoundarySide,
) -> Double {
  if shape == SQUARE {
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
    SAW => if side is Before && num == 0L { 1.0 } else { phase }
    ISAW => if side is Before && num == 0L { 0.0 } else { 1.0 - phase }
    SINE => 0.5 + 0.5 * @trig.sine_of_turns(phase)
    COSINE => 0.5 + 0.5 * @trig.cosine_of_turns(phase)
    TRI => if phase < 0.5 { 2.0 * phase } else { 2.0 - 2.0 * phase }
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
  let progress = if shape == RAMP {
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
      Sequence | Weighted | Euclid => {
        let ends = node.step_ends(image)
        let count = node.step_count(image)
        let step = step_at(time, image, ends, count, self.side)
        guard node.child_at_step(image, step) is Some(child) else {
          return @control.ControlValue::absent()
        }
        let start = ends.start(image, step)
        change_rate(
          time,
          rate_num=ends.end(image, count - 1).to_int64(),
          rate_den=(ends.end(image, step) - start).to_int64(),
          offset=-start.to_int64(),
          anchor=time.cycle_at(self.side),
        )
        continue child
      }
      Fast | Slow => {
        self.enter_rate(image, node, is_one_shot~)
        continue node.child(image, 0)
      }
      Rev => {
        self.enter_mirror()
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
    if entry_tick != 0L {
      subtract(self.age, entry_tick, ticks)
    }
    self.age_rate_num = 1L
    self.age_rate_den = 1L
  }
  guard self.enter_clock(image, clock, is_one_shot~) else {
    return @control.ControlValue::absent()
  }
  if control.has_provider(image) {
    self.value_of(image, control.provider(image), is_one_shot~)
  } else {
    @control.ControlValue(control.fixed_value(image))
  }
}

///|
/// What reads the controls of a route.
priv enum RouteReading {
  /// A note that starts, everything that its instrument has.
  Onset
  /// A note that sounds, what changes for it.
  Follow
  /// An effect, what is about sound, up to the next effect.
  Effect
}

///|
/// Where a control goes in the values that are read, if this reading has it. What is about
/// sound outside of an effect is about the whole that comes from it.
fn RouteReading::slot_to_write(
  self : RouteReading,
  schema : Schema,
  wanted : ControlSet,
  key : Int32,
  has_passed_effect~ : Bool,
) -> Int32? {
  let is_read = match self {
    Effect => @control.Control::is_encoded_about_sound(key)
    Onset | Follow =>
      !(has_passed_effect && @control.Control::is_encoded_about_sound(key))
  }
  guard is_read && schema.slot_of_encoded(key) is Some(slot) else {
    return None
  }
  guard !(self is Follow) || wanted.contains(slot) else { return None }
  Some(slot)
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
  let mut has_passed_effect = false
  for step = innermost; step.exists(); step = step.outward(image) {
    self.visits += 1
    if step.effect(image) is Some(_) {
      let ends_here = match reading {
        Effect => true
        Follow => !wanted.reaches_past_effects()
        Onset => false
      }
      if ends_here {
        break
      }
      has_passed_effect = true
      continue
    }
    let control = step.control(image)
    guard control.key_for(image, schema.instrument) is Some(key) else {
      continue
    }
    guard reading.slot_to_write(schema, wanted, key, has_passed_effect~)
      is Some(slot) else {
      continue
    }
    let outer = self.read_control(
      image,
      control,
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
}

///|
/// The most visits of a `ControlReader` that the control on this step costs, beside that of
/// the step itself.
fn RouteStep::control_reads(self : RouteStep, image : ScoreImage) -> Int32 {
  self.clock(image).length(image) + self.control(image).provider_reads(image)
}

///|
/// The most that a note costs that starts on `route`, whatever plays it. It passes every
/// step, also those of effects.
pub fn onset_reads_on_route(image : ScoreImage, route : Route) -> Int32 {
  let mut reads = 0
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    reads += 1
    if step.effect(image) is None {
      reads += step.control_reads(image)
    }
  }
  reads
}
