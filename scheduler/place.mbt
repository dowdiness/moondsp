///|
/// An effect that a score writes once after a phrase. All notes of the phrase go
/// through it together, and its past goes on when they are over.
pub struct Place {
  /// One graph for each ear.
  priv left : @moondsp.PatchRuntime[@moondsp.PatchControl]
  priv right : @moondsp.PatchRuntime[@moondsp.PatchControl]
  /// Whether it sounds by itself, so that it never comes to an end.
  priv hums : Bool
  /// The place that it plays into, before this one in the score, or -1 for the mix.
  priv into : Int32
  priv section : Int32
  priv input : @moondsp.PlaceInput
  /// Otherwise it is silent, inside too, until something plays into it.
  priv mut is_awake : Bool
  /// Whether its section plays, or something still sounds in it.
  priv mut is_held : Bool
  // What happened since that was last decided.
  priv mut is_played : Bool
  priv mut is_fed : Bool
  /// How much of one that hums is heard, in samples of its fade.
  priv mut level : Int32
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
    is_played: false,
    is_fed: false,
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
  self.is_played = false
  self.is_fed = false
}

///|
/// Decide whether it goes on, by what happened since this was last asked.
fn Place::look(self : Place) -> Unit {
  let is_held = self.is_played || self.is_fed
  if self.hums {
    if is_held {
      self.is_awake = true
    } else if self.is_awake && self.level == 0 {
      self.sleep()
    }
  } else if self.is_awake &&
    !self.is_fed &&
    self.left.has_finished() &&
    self.right.has_finished() {
    self.sleep()
  }
  if is_held != self.is_held {
    self.is_held = is_held
    self.left.release_loops(!is_held)
    self.right.release_loops(!is_held)
  }
  self.is_played = false
  self.is_fed = false
}

///|
/// Add `count` samples to `output`, starting at `offset`.
fn Place::render(
  self : Place,
  output : @moondsp.MutStereoView,
  offset : Int32,
  count : Int32,
  fade : Int32,
) -> Unit {
  let { input, .. } = self
  ignore(self.left.feed_buffers(input.left(), input.left(), count))
  ignore(self.right.feed_buffers(input.right(), input.right(), count))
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
}

///|
/// The places of one score, which plays on one scheduler.
pub struct Places {
  priv places : FixedArray[Place]
  /// Those of `places`, for the voices.
  priv inputs : FixedArray[@moondsp.PlaceInput]
  /// The section that each part of the score plays.
  priv sections : ReadOnlyArray[Int32]
  priv fade : Int32
  /// How often they are looked at, in samples.
  priv period : Int32
  /// Samples since then.
  priv mut age : Int32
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
fn Places::none(ctx : @moondsp.DspContext) -> Places {
  Places(ctx, [], [])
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
/// How many samples there are until the places are looked at.
fn Places::until_look(self : Places) -> Int32 {
  self.period - self.age
}

///|
/// At fixed samples, so that nothing depends on the blocks of a host.
fn Places::look(self : Places) -> Unit {
  self.age = 0
  for place in self.places {
    place.look()
  }
}

///|
/// The score reaches the part at `part`, -1 for a pattern without parts.
fn Places::play(self : Places, part : Int32) -> Unit {
  guard !self.is_empty() else { return }
  let section = self.sections[part.max(0)]
  for place in self.places {
    if place.section == section {
      place.is_played = true
    }
  }
}

///|
/// What voices added to their inputs goes through the places, from the inside out, and
/// is added to `output`.
fn Places::render(
  self : Places,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
) -> Unit {
  for i in self.places.length()>..0 {
    let place = self.places[i]
    if place.input.is_fed() {
      place.is_fed = true
      place.is_awake = true
    }
    guard place.is_awake else { continue }
    if place.into < 0 {
      place.render(output, offset, count, self.fade)
    } else {
      place.render(self.inputs[place.into].feed(), 0, count, self.fade)
    }
    place.input.empty()
  }
  self.age += count
}
