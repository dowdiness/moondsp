///|
/// An effect that a score writes once after a phrase. All notes of the phrase go
/// through it together, and its past goes on when they are over.
struct Place {
  /// One graph for each ear.
  left : @moondsp.PatchRuntime[@moondsp.PatchControl]
  right : @moondsp.PatchRuntime[@moondsp.PatchControl]
  /// Whether it sounds by itself, so that it never comes to an end.
  hums : Bool
  /// The place that it plays into, before this one in the score, or -1 for the mix.
  into : Int32
  section : Int32
  input : @moondsp.PlaceInput
  /// Otherwise it is silent, inside too, until something plays into it.
  mut is_awake : Bool
  /// Whether its section plays, or notes still sound in it. Otherwise its loops fade out.
  mut is_held : Bool
  /// Whether that was so at any time since it was last decided.
  mut is_called : Bool
  /// How much of one that hums is heard, in samples of its fade.
  mut level : Int32
}

///|
/// Not on the audio thread: it allocates all that the place needs to play.
pub fn Place::Place(
  ctx : @moondsp.DspContext,
  patch : @moondsp.Patch[@moondsp.PatchControl],
  hums~ : Bool,
  into~ : Int32,
  section~ : Int32,
) -> Place raise @moondsp.PatchCompileError {
  {
    left: @moondsp.PatchRuntime(patch, ctx),
    right: @moondsp.PatchRuntime(patch, ctx),
    hums,
    into,
    section,
    input: @moondsp.PlaceInput(ctx),
    is_awake: false,
    is_held: true,
    is_called: false,
    level: 0,
  }
}

///|
/// Forget the past.
fn Place::sleep(self : Place) -> Unit {
  self.left.reset()
  self.right.reset()
  self.is_awake = false
  self.level = 0
}

///|
fn Place::reset(self : Place) -> Unit {
  if self.is_awake {
    self.sleep()
  }
  self.input.empty()
  self.is_held = true
  self.is_called = false
}

///|
/// Decide whether it goes on, by what happened since this was last asked.
fn Place::look(self : Place) -> Unit {
  self.is_held = self.is_called
  self.is_called = false
  if self.hums && self.is_held {
    self.is_awake = true
  }
  guard self.is_awake else { return }
  let is_over = if self.hums {
    !self.is_held && self.level == 0
  } else {
    self.left.has_finished() && self.right.has_finished()
  }
  if is_over {
    self.sleep()
  } else {
    self.left.release_loops(!self.is_held)
    self.right.release_loops(!self.is_held)
  }
}

///|
/// Add `count` samples to `output`, starting at `offset`, and count what was not finite.
fn Place::render(
  self : Place,
  output : @moondsp.MutStereoView,
  offset : Int32,
  count : Int32,
  fade : Int32,
) -> Int32 {
  let { input, .. } = self
  let mut sanitized = if input.is_fed() { input.sanitize(count) } else { 0 }
  ignore(self.left.feed_buffers(input.left(), input.left(), count))
  ignore(self.right.feed_buffers(input.right(), input.right(), count))
  sanitized += self.left.last_sanitized_count() +
    self.right.last_sanitized_count()
  let left = self.left.output().left()
  let right = self.right.output().right()
  let out_l = output.left()
  let out_r = output.right()
  if self.hums && (!self.is_held || self.level < fade) {
    let step = if self.is_held { 1 } else { -1 }
    for i in 0..<count {
      self.level = (self.level + step).max(0).min(fade)
      let gain = Float::from_int(self.level) / Float::from_int(fade)
      out_l[offset + i] += left[i] * gain
      out_r[offset + i] += right[i] * gain
    }
  } else {
    for i in 0..<count {
      out_l[offset + i] += left[i]
      out_r[offset + i] += right[i]
    }
  }
  sanitized
}

///|
/// The places of one score, which plays on one scheduler.
struct Places {
  places : FixedArray[Place]
  /// Those of `places`, for the voices.
  inputs : FixedArray[@moondsp.PlaceInput]
  /// The section that each part of the score plays.
  sections : ReadOnlyArray[Int32]
  fade : Int32
  /// How often they are looked at, in samples. So nothing depends on the blocks of a
  /// host.
  period : Int32
  /// Samples since then.
  mut age : Int32
}

///|
/// One that hums starts and stops in so long.
const HUM_FADE_SECONDS : Double = 0.005

///|
/// `places` in the order in which the routes of the score number them. Each plays into
/// one before it. `sections` has the section of each part, or one for a pattern.
pub fn Places::Places(
  ctx : @moondsp.DspContext,
  places : Array[Place],
  sections : ReadOnlyArray[Int32],
) -> Places {
  for i, place in places {
    guard place.into < i else { abort("a place plays into one before it") }
  }
  {
    places: FixedArray::from_array(places[:]),
    inputs: FixedArray::from_array(places.map(place => place.input)[:]),
    sections,
    fade: (HUM_FADE_SECONDS * ctx.sample_rate().hz()).to_int().max(1),
    period: ctx.block_size(),
    age: 0,
  }
}

///|
/// Those of a score without effects.
pub let no_places : Places = {
  places: [],
  inputs: [],
  sections: [],
  fade: 1,
  period: 1,
  age: 0,
}

///|
pub fn Places::length(self : Places) -> Int32 {
  self.places.length()
}

///|
fn Places::is_empty(self : Places) -> Bool {
  self.places.is_empty()
}

///|
fn Places::reset(self : Places) -> Unit {
  for place in self.places {
    place.reset()
  }
  self.age = 0
}

///|
/// Whether anything of the past of one can still be heard.
fn Places::may_sound(self : Places) -> Bool {
  self.places.any(place => place.is_awake)
}

///|
/// How many of `frames` can be rendered at once. All others end where they are looked at.
fn Places::slice(self : Places, frames : Int32) -> Int32 {
  if self.is_empty() {
    frames
  } else {
    frames.min(self.period - self.age)
  }
}

///|
/// The score reaches the part at `part`, -1 for a pattern without parts.
fn Places::play(self : Places, part : Int32) -> Unit {
  guard !self.is_empty() else { return }
  let section = self.sections[part.max(0)]
  for place in self.places {
    if place.section == section {
      place.is_called = true
    }
  }
}

///|
/// What voices added to their inputs goes through the places, from the inside out, and
/// is added to `output`. At most `slice` samples. Counts what was not finite.
fn Places::render(
  self : Places,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
) -> Int32 {
  guard !self.is_empty() else { return 0 }
  let mut sanitized = 0
  for i in self.places.length()>..0 {
    let place = self.places[i]
    if place.input.is_fed() {
      place.is_called = true
      place.is_awake = true
    }
    guard place.is_awake else { continue }
    sanitized += if place.into < 0 {
      place.render(output, offset, count, self.fade)
    } else {
      place.render(self.inputs[place.into].feed(), 0, count, self.fade)
    }
    place.input.empty()
  }
  self.age += count
  if self.age >= self.period {
    self.age = 0
    for place in self.places {
      place.look()
    }
  }
  sanitized
}
