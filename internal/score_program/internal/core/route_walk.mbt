///|
/// Who reads the controls of a route.
priv enum RouteReading {
  /// A note that starts, everything that its instrument has.
  Onset
  /// A note that sounds, some controls.
  Follow
  /// An effect, what is about sound.
  Effect
}

///|
/// Goes along a route from the inside out, and stops at each control that is read there.
///
/// A note goes through the effects that are on its route. What is about sound outside of one
/// is about the whole that comes from the effect, and so the effect reads it and the note does
/// not. An effect reads up to the next one.
///
/// Its owner makes it once and uses it again. It keeps nothing of a score.
priv struct RouteWalk {
  mut reading : RouteReading
  mut has_passed_effect : Bool
  /// The step that it stopped at.
  mut step : RouteStep
  /// What the control there sets, as `@control.Control::encode` writes it.
  mut key : Int32
  /// Where it goes on.
  mut outward : RouteStep
  /// How many steps it has gone, also those that it did not stop at.
  mut steps : Int32
}

///|
fn RouteWalk::RouteWalk() -> RouteWalk {
  {
    reading: Onset,
    has_passed_effect: false,
    step: @layout.no_step,
    key: 0,
    outward: @layout.no_step,
    steps: 0,
  }
}

///|
fn RouteWalk::begin(
  self : RouteWalk,
  innermost : RouteStep,
  reading : RouteReading,
) -> Unit {
  self.reading = reading
  self.has_passed_effect = false
  self.outward = innermost
  self.steps = 0
}

///|
/// Go to the next control that is read, and give its slot in `schema`. A note that sounds
/// reads those in `wanted`.
fn RouteWalk::next(
  self : RouteWalk,
  image : ScoreImage,
  schema : Schema,
  wanted : ControlSet,
) -> Int32? {
  while self.outward.exists() {
    let step = self.outward
    self.steps += 1
    if step.effect(image) is Some(_) {
      let goes_on = match self.reading {
        Onset => true
        Follow => wanted.reaches_past_effects()
        Effect => false
      }
      self.outward = if goes_on { step.outward(image) } else { @layout.no_step }
      self.has_passed_effect = true
      continue
    }
    self.outward = step.outward(image)
    guard step.control(image).key_for(image, schema.instrument) is Some(key) &&
      self.reads(key) &&
      schema.slot_of_encoded(key) is Some(slot) &&
      (!(self.reading is Follow) || wanted.contains(slot)) else {
      continue
    }
    self.step = step
    self.key = key
    return Some(slot)
  }
  None
}

///|
fn RouteWalk::reads(self : RouteWalk, key : Int32) -> Bool {
  if self.reading is Effect {
    @control.Control::is_encoded_about_sound(key)
  } else {
    !(self.has_passed_effect && @control.Control::is_encoded_about_sound(key))
  }
}

///|
/// The most visits of a `ControlReader` that reading all of it costs.
fn RouteWalk::read_cost(
  self : RouteWalk,
  image : ScoreImage,
  innermost : RouteStep,
  reading : RouteReading,
  schema : Schema,
  wanted : ControlSet,
) -> Int32 {
  let mut reads = 0
  self.begin(innermost, reading)
  while self.next(image, schema, wanted) is Some(_) {
    reads += self.step.control_reads(image)
  }
  self.steps + reads
}

///|
/// The most visits of a `ControlReader` that the control on this step costs, beside that of
/// the step itself.
fn RouteStep::control_reads(self : RouteStep, image : ScoreImage) -> Int32 {
  self.clock(image).length(image) + self.control(image).provider_reads(image)
}

///|
/// The most that a note costs that starts on `route`, whatever plays it: every control
/// there, also those that only other instruments have.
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

///|
/// The innermost effect on `route`. What stands there goes into it.
pub fn effect_on_route(image : ScoreImage, route : Route) -> Int32? {
  for step = route.innermost(); step.exists(); step = step.outward(image) {
    if step.effect(image) is Some(effect) {
      return Some(effect)
    }
  }
  None
}
