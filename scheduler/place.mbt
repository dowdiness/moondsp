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
  /// Its marks on the routes of the score.
  ways : ReadOnlyArray[Int32]
  /// What the score changes in the graphs: values in the brackets, and filters.
  inputs : FixedArray[PlaceControl]
  filters : FixedArray[PlaceControl]
  strip : Strip
  /// Whether the score has said something to it.
  mut is_told : Bool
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
/// A value in the brackets of a place that is not one number: the control of its patch,
/// what reads it in the program, and what it is where the score leaves it out.
pub(all) struct PlaceValue {
  key : @moondsp.PatchControl
  reader : Int32
  usual : Double
}

///|
/// A control of the graphs of a place.
priv struct PlaceControl {
  left : @moondsp.ParamHandle[@moondsp.PatchControl]
  right : @moondsp.ParamHandle[@moondsp.PatchControl]
  /// What reads it in the program, or the code of a filter's control.
  source : Int32
  usual : Double
  mut value : Double
}

///|
/// Not on the audio thread: it allocates all that the place needs to play.
pub fn Place::Place(
  ctx : @moondsp.DspContext,
  patch : @moondsp.Patch[@moondsp.PatchControl],
  hums~ : Bool,
  into~ : Int32,
  section~ : Int32,
  ways~ : ReadOnlyArray[Int32],
  inputs~ : Array[PlaceValue],
) -> Place raise @moondsp.PatchCompileError {
  let left = @moondsp.PatchRuntime(patch, ctx, glides=true)
  let right = @moondsp.PatchRuntime(patch, ctx, glides=true)
  let control = (key, source, usual) => {
    // An effect need not use all its inputs, or have filters after it.
    match (left.control(key), right.control(key)) {
      (Some(left), Some(right)) =>
        Some(PlaceControl::{ left, right, source, usual, value: usual, })
      _ => None
    }
  }
  let filters : Array[(@moondsp.PatchControl, @control.Control)] = [
    (LowpassCutoff, LowpassCutoff),
    (LowpassResonance, LowpassResonance),
    (HighpassCutoff, HighpassCutoff),
    (HighpassResonance, HighpassResonance),
  ]
  {
    left,
    right,
    hums,
    into,
    section,
    input: @moondsp.PlaceInput(ctx),
    ways,
    inputs: FixedArray::from_array(
      inputs.filter_map(each => control(each.key, each.reader, each.usual))[:],
    ),
    filters: FixedArray::from_array(
      filters.filter_map(each => {
        let (key, code) = each
        patch
        .bindings()
        .default_value(key)
        .bind(usual => control(key, code.encode(), usual))
      })[:],
    ),
    strip: Strip(),
    is_told: false,
    is_awake: false,
    is_held: true,
    is_called: false,
    level: 0,
  }
}

///|
fn Place::apply(self : Place, control : PlaceControl) -> Unit {
  // One that the graph refuses keeps its last value, as in a voice.
  ignore(self.left.set_handle(control.left, control.value))
  ignore(self.right.set_handle(control.right, control.value))
}

///|
fn Place::set(self : Place, control : PlaceControl, value : Double) -> Unit {
  if control.value != value {
    control.value = value
    self.apply(control)
  }
}

///|
/// Take what the score says to it at the moment that `reader` reads. While nothing
/// plays that leads to it, it keeps what it was told before. `said` is scratch, with room
/// for all common controls.
fn Place::follow(
  self : Place,
  reader : @read.PlaceReader,
  cursor : @read.ControlCursor,
  said : FixedArray[@control.ControlValue],
  period : Int32,
) -> Unit {
  let way = @read.find_way(reader, self.ways)
  guard way != 0 else { return }
  for input in self.inputs {
    let value = @read.place_value(reader, way, input.source)
    self.set(input, value.unwrap_or(input.usual))
  }
  said.fill(@control.ControlValue::absent())
  @read.begin_way(reader, way)
  while @read.next_control(cursor) {
    let code = @read.control_key_code(cursor)
    said[code] = @control.Control::apply_encoded(
      code,
      current=said[code],
      outer=@read.control_value(cursor),
    )
  }
  for filter in self.filters {
    self.set(filter, said[filter.source].unwrap_or(filter.usual))
  }
  // Nothing is heard of one that sleeps, so it need not go there in a line.
  let period = if self.is_told && self.is_awake { period } else { 0 }
  self.strip.aim(said, period)
  self.is_told = true
}

///|
/// Forget the past, but not what the score said.
fn Place::sleep(self : Place) -> Unit {
  self.left.reset()
  self.right.reset()
  for control in self.inputs {
    self.apply(control)
  }
  for control in self.filters {
    self.apply(control)
  }
  self.strip.arrive()
  self.is_awake = false
  self.level = 0
}

///|
/// Forget what the score said too.
fn Place::reset(self : Place) -> Unit {
  for control in self.inputs {
    control.value = control.usual
  }
  for control in self.filters {
    control.value = control.usual
  }
  self.strip.reset()
  self.sleep()
  self.input.empty()
  self.is_told = false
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
/// Add `count` samples to `output` from `offset` on, and what is sent to the two others,
/// where they are not empty. `duck` has the share of `.duck` for each sample, if any.
/// Counts what was not finite.
fn Place::render(
  self : Place,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
  duck : ArrayView[Float],
  offset : Int32,
  count : Int32,
  fade : Int32,
) -> Int32 {
  let { input, strip, .. } = self
  let mut sanitized = if input.is_fed() { input.sanitize(count) } else { 0 }
  ignore(self.left.feed_buffers(input.left(), input.left(), count))
  ignore(self.right.feed_buffers(input.right(), input.right(), count))
  sanitized += self.left.last_sanitized_count() +
    self.right.last_sanitized_count()
  let left = self.left.output().left
  let right = self.right.output().right
  let out_l = output.left
  let out_r = output.right
  let is_ducked = duck.length() > 0 &&
    (strip.duck.now > 0.0 || strip.duck.goal > 0.0)
  let is_fading = self.hums && (!self.is_held || self.level < fade)
  if strip.is_still() && !is_ducked && !is_fading {
    let gain_l = strip.left.now
    let gain_r = strip.right.now
    for i in 0..<count {
      out_l[offset + i] += left[i] * gain_l
      out_r[offset + i] += right[i] * gain_r
    }
    send(left, right, reverb, offset, count, gain_l, gain_r, strip.reverb.now)
    send(left, right, delay, offset, count, gain_l, gain_r, strip.delay.now)
    return sanitized
  }
  let has_reverb = reverb.length() > 0
  let has_delay = delay.length() > 0
  let step = if self.is_held { 1 } else { -1 }
  for i in 0..<count {
    let mut gain : Float = 1.0
    if is_fading {
      self.level = (self.level + step).max(0).min(fade)
      gain = Float::from_int(self.level) / Float::from_int(fade)
    }
    let depth = strip.duck.next()
    if is_ducked {
      gain *= @moondsp.sample_duck_gain(duck, i, depth)
    }
    let l = left[i] * gain * strip.left.next()
    let r = right[i] * gain * strip.right.next()
    out_l[offset + i] += l
    out_r[offset + i] += r
    let share = strip.reverb.next()
    if has_reverb {
      reverb.left[offset + i] += l * share
      reverb.right[offset + i] += r * share
    }
    let share = strip.delay.next()
    if has_delay {
      delay.left[offset + i] += l * share
      delay.right[offset + i] += r * share
    }
  }
  sanitized
}

///|
fn send(
  left : ArrayView[Float],
  right : ArrayView[Float],
  bus : @moondsp.MutStereoView,
  offset : Int32,
  count : Int32,
  gain_l : Float,
  gain_r : Float,
  share : Float,
) -> Unit {
  guard share != 0.0 && bus.length() > 0 else { return }
  let bus_l = bus.left
  let bus_r = bus.right
  for i in 0..<count {
    bus_l[offset + i] += left[i] * gain_l * share
    bus_r[offset + i] += right[i] * gain_r * share
  }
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
  /// What the score says to the place that is read, by control.
  said : FixedArray[@control.ControlValue]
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
    fade: (HUM_FADE_SECONDS * ctx.sample_rate.hz).to_int().max(1),
    said: FixedArray::make(controls.length(), @control.ControlValue::absent()),
    period: ctx.block_size,
    age: 0,
  }
}

///|
let no_send : @moondsp.MutStereoView = @moondsp.MutStereoView::empty()

///|
/// Those of a score without effects.
pub let no_places : Places = {
  places: [],
  inputs: [],
  sections: [],
  fade: 1,
  said: [],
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
/// Take what the score that `run` plays says at the moment `ahead` ticks after now.
fn Places::follow(
  self : Places,
  reader : @read.PlaceReader,
  cursor : @read.ControlCursor,
  run : @read.Performance,
  ahead : Int64,
) -> Unit {
  guard !self.is_empty() else { return }
  @read.read_at(reader, run, ahead)
  while true {
    let part = @read.next_part(reader)
    guard part >= 0 else { break }
    let section = self.sections[part]
    for place in self.places {
      if place.section == section {
        place.follow(reader, cursor, self.said, self.period)
      }
    }
  }
}

///|
/// What voices added to their inputs goes through the places, from the inside out, and
/// is added to `output` and the two sends. At most `slice` samples. Counts what was not
/// finite.
fn Places::render(
  self : Places,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
  duck : ArrayView[Float],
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
      place.render(output, reverb, delay, duck, offset, count, self.fade)
    } else {
      // No effect can follow what is sent to the reverb or the delay.
      let bus = self.inputs[place.into].feed()
      place.render(bus, no_send, no_send, duck, 0, count, self.fade)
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
