///|
/// What a sounding note needs to read its controls again: its route, and where it is in
/// time. A voice or a note that waits to start has one and uses it again. It copies the
/// clock, and keeps nothing of the query.
struct Follower {
  mut image : ScoreImage
  mut route : Route
  mut row : PartRow?
  mut lap : Int64
  mut entry_tick : Int64
  mut ticks : Int64
  mut schema : Schema
  /// What changes for the note while it sounds.
  followed : ControlSet
  /// What could, while `choose_controls` runs.
  candidates : ControlSet
  mut read_cost : Int32
}

///|
pub fn follower() -> Follower {
  {
    image: no_image,
    route: no_route,
    row: None,
    lap: 0L,
    entry_tick: 0L,
    ticks: 1L,
    schema: builtin_schema,
    followed: ControlSet(),
    candidates: ControlSet(),
    read_cost: 0,
  }
}

///|
pub fn retire(follower : Follower) -> Unit {
  follower.image = no_image
  follower.follow_nothing()
}

///|
fn Follower::follow_nothing(self : Follower) -> Unit {
  self.followed.clear()
  self.schema = builtin_schema
  self.read_cost = 0
}

///|
pub fn retains(follower : Follower, program : Program) -> Bool {
  physical_equal(follower.image.0, program.image.0)
}

///|
pub fn transfer(source : Follower, target : Follower) -> Unit {
  target.image = source.image
  target.route = source.route
  target.row = source.row
  target.lap = source.lap
  target.entry_tick = source.entry_tick
  target.ticks = source.ticks
  target.schema = source.schema
  target.followed.copy_from(source.followed)
  target.read_cost = source.read_cost
  retire(source)
}

///|
/// The most reads that one block costs.
pub fn follower_reads(follower : Follower) -> Int32 {
  follower.read_cost
}

///|
pub fn follows(follower : Follower, control : @control.Control) -> Bool {
  follower.schema.followed_slot(control) is Some(slot) &&
  follower.followed.contains(slot)
}

///|
/// Whether it goes through a branch of an `.every`, by which even a fixed value changes.
fn ClockStep::has_branch(self : ClockStep, image : ScoreImage) -> Bool {
  for step = self; step.exists(); step = step.outward(image) {
    if step.node(image).operation(image) is Every {
      return true
    }
  }
  false
}

///|
fn ClockStep::length(self : ClockStep, image : ScoreImage) -> Int32 {
  let mut steps = 0
  for step = self; step.exists(); step = step.outward(image) {
    steps += 1
  }
  steps
}

///|
/// The slot of a control that `controls` has on this step, if a note reads it there. What
/// is about sound outside of an effect is about the whole that comes from it.
fn RouteStep::slot_in(
  self : RouteStep,
  image : ScoreImage,
  schema : Schema,
  controls : ControlSet,
  has_passed_effect~ : Bool,
) -> Int32? {
  guard self.control(image).key_for(image, schema.instrument) is Some(key) else {
    return None
  }
  guard !(has_passed_effect && @control.Control::is_encoded_about_sound(key)) else {
    return None
  }
  guard schema.slot_of_encoded(key) is Some(slot) && controls.contains(slot) else {
    return None
  }
  Some(slot)
}

///|
/// Choose from `controls` those that change on `route`, and count what reading them costs.
/// Only what is outside of the last fixed value that replaces a control can change it.
fn Follower::choose_controls(
  self : Follower,
  image : ScoreImage,
  route : Route,
  controls : ReadOnlyArray[@control.Control],
  schema : Schema,
) -> Unit {
  let { followed, candidates, .. } = self
  followed.clear()
  candidates.clear()
  for control in controls {
    if control.follows() {
      guard schema.followed_slot(control) is Some(slot) else {
        abort("a control that is followed is not in the schema")
      }
      candidates.add(slot)
    }
  }
  guard !candidates.is_empty() else {
    self.follow_nothing()
    return
  }
  let mut has_passed_effect = false
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    if step.effect(image) is Some(_) {
      guard candidates.reaches_past_effects() else { break }
      has_passed_effect = true
      continue
    }
    guard step.slot_in(image, schema, candidates, has_passed_effect~)
      is Some(slot) else {
      continue
    }
    let control = step.control(image)
    if control.has_provider(image) || step.clock(image).has_branch(image) {
      followed.add(slot)
    } else if schema.keys[slot].nesting() is Override {
      followed.remove(slot)
    }
  }
  if followed.is_empty() {
    self.follow_nothing()
  } else {
    self.schema = schema
    self.read_cost = self.count_reads(image, route)
  }
}

///|
/// The most visits of a `ControlReader` that reading `followed` on `route` costs.
fn Follower::count_reads(
  self : Follower,
  image : ScoreImage,
  route : Route,
) -> Int32 {
  let { schema, followed, .. } = self
  let mut reads = 0
  let mut has_passed_effect = false
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    reads += 1
    if step.effect(image) is Some(_) {
      guard followed.reaches_past_effects() else { break }
      has_passed_effect = true
    } else if step.slot_in(image, schema, followed, has_passed_effect~)
      is Some(_) {
      reads += step.clock(image).length(image) +
        step.control(image).provider_reads(image)
    }
  }
  reads
}

///|
pub fn follower_read_cost(
  image : ScoreImage,
  route : Route,
  controls : ReadOnlyArray[@control.Control],
) -> Int32 {
  let follower = follower()
  follower.choose_controls(image, route, controls, Schema(controls))
  follower.read_cost
}

///|
/// Follow note `i` of `query` in those of `controls` that change while it sounds.
pub fn follow_note(
  follower : Follower,
  query : ScoreQuery,
  i : Int32,
  controls : ReadOnlyArray[@control.Control],
  schema~ : Schema = builtin_schema,
) -> Unit {
  let { route, .. } = query.notes[i]
  follower.choose_controls(query.image, route, controls, schema)
  if follower.followed.is_empty() {
    follower.image = no_image
    return
  }
  follower.image = query.image
  follower.route = route
  follower.row = query.row
  follower.lap = query.lap
  follower.entry_tick = query.entry_tick
  follower.ticks = query.ticks
}

///|
/// Set `time` to `tick` on the clock of the section that the note is in.
fn Follower::locate(self : Follower, time : Position, tick : Int64) -> Unit {
  time.from_tick(tick, self.ticks)
  if self.row is Some(row) {
    row.enter_clock(self.image, time, self.lap)
  }
}
