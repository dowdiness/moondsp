///|
/// An effect of a score, as it was compiled.
pub(all) struct PlaceSpec {
  id : @identity.EffectId
  patch : @moondsp.Patch[@moondsp.PatchControl]
  /// Whether it sounds by itself, so that it never comes to an end.
  hums : Bool
  /// The number of the one that it plays into, which is before it, or -1 for the mix.
  into : Int32
  section : Int32
  /// Its marks on the routes of the score.
  ways : ReadOnlyArray[Int32]
  inputs : ReadOnlyArray[PlaceValue]
}

///|
/// A value in the brackets of an effect that is not one number: a control of its patch,
/// what reads it in the program, and what it is where the score leaves it out.
pub(all) struct PlaceValue {
  key : @moondsp.PatchControl
  reader : Int32
  usual : Double
}

///|
/// The effects of a score, in the order in which its routes number them, and the section
/// of each part, or one for a pattern.
pub(all) struct PlaceSpecs {
  written : ReadOnlyArray[PlaceSpec]
  sections : ReadOnlyArray[Int32]
}

///|
/// Those of a score without effects.
pub let no_places : PlaceSpecs = { written: [], sections: [], }

///|
/// An effect that a score writes once after a phrase. All notes of the phrase go
/// through it together, and its past goes on when they are over.
priv struct Place {
  /// What it is in the score that it listens to.
  mut spec : PlaceSpec
  /// One graph for each ear.
  left : @moondsp.PatchRuntime[@moondsp.PatchControl]
  right : @moondsp.PatchRuntime[@moondsp.PatchControl]
  /// The place that it plays into, or the mix.
  into : Place?
  input : @moondsp.PlaceInput
  /// The values in its brackets, in the order of `spec.inputs`.
  inputs : FixedArray[PlaceControl]
  filters : FixedArray[PlaceFilter]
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
  /// Whether it has to give way to later ones.
  mut is_leaving : Bool
  /// How many samples it can still be heard once it is leaving.
  mut notice : Int32
}

///|
/// A control of the graphs of a place, and its value.
priv struct PlaceControl {
  left : @moondsp.ParamHandle[@moondsp.PatchControl]
  right : @moondsp.ParamHandle[@moondsp.PatchControl]
  mut value : Double
}

///|
/// A control of a filter behind an effect.
priv struct PlaceFilter {
  control : PlaceControl
  code : Int32
  usual : Double
}

///|
/// Not on the audio thread: it allocates all that the place needs to play.
fn Place::Place(
  ctx : @moondsp.DspContext,
  spec : PlaceSpec,
  into : Place?,
  fades : Fades,
) -> Place {
  let { patch, inputs, .. } = spec
  let runtime = () => {
    @moondsp.PatchRuntime(patch, ctx, glides=true) catch {
      error => abort("an effect was not checked: \{error}")
    }
  }
  let (left, right) = (runtime(), runtime())
  let control = (key, value) => {
    guard (left.control(key), right.control(key)) is (Some(left), Some(right)) else {
      abort("the patch of an effect has no control for a value")
    }
    PlaceControl::{ left, right, value, }
  }
  let filters : Array[(@moondsp.PatchControl, @control.Control)] = [
    (LowpassCutoff, LowpassCutoff),
    (LowpassResonance, LowpassResonance),
    (HighpassCutoff, HighpassCutoff),
    (HighpassResonance, HighpassResonance),
  ]
  {
    spec,
    left,
    right,
    into,
    input: @moondsp.PlaceInput(ctx),
    inputs: FixedArray::from_iter(
      inputs.iter().map(each => control(each.key, each.usual)),
    ),
    filters: FixedArray::from_array(
      filters.filter_map(each => {
        let (key, code) = each
        patch
        .bindings()
        .default_value(key)
        .map(usual => PlaceFilter::{
          control: control(key, usual),
          code: code.encode(),
          usual,
        })
      })[:],
    ),
    strip: Strip(),
    is_told: false,
    is_awake: false,
    is_held: true,
    is_called: false,
    level: 0,
    is_leaving: false,
    notice: fades.notice,
  }
}

///|
/// Whether it goes on as `spec` of the next score, where that plays into `into`. What stands
/// after it is of its patch if it changes what it sounds like.
fn Place::goes_on_as(self : Place, spec : PlaceSpec, into : Place?) -> Bool {
  let goes_there = match (self.into, into) {
    (None, None) => true
    (Some(old), Some(new)) => physical_equal(old, new)
    _ => false
  }
  let old = self.spec
  goes_there &&
  old.id == spec.id &&
  old.hums == spec.hums &&
  old.patch == spec.patch &&
  old.inputs.map(each => each.key) == spec.inputs.map(each => each.key)
}

///|
/// How many reads it costs in a block at most, by the score that it listens to.
fn Place::reads(self : Place, program : @read.Program) -> Int32 {
  let { ways, inputs, .. } = self.spec
  @read.place_reads(program, ways, inputs.map(each => each.reader))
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
  let { ways, inputs, .. } = self.spec
  let way = @read.find_way(reader, ways)
  guard way != 0 else { return }
  for i, control in self.inputs {
    let { reader: number, usual, .. } = inputs[i]
    let value = @read.place_value(reader, way, number)
    self.set(control, value.unwrap_or(usual))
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
    let { control, code, usual, } = filter
    self.set(control, said[code].unwrap_or(usual))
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
  for filter in self.filters {
    self.apply(filter.control)
  }
  self.strip.arrive()
  self.is_awake = false
  self.level = 0
}

///|
/// Forget what the score said too.
fn Place::reset(self : Place) -> Unit {
  for i, control in self.inputs {
    control.value = self.spec.inputs[i].usual
  }
  for filter in self.filters {
    filter.control.value = filter.usual
  }
  self.strip.reset()
  self.sleep()
  self.input.empty()
  self.is_told = false
  self.is_held = true
  self.is_called = false
}

///|
/// Whether it gave way.
fn Place::is_gone(self : Place) -> Bool {
  self.notice == 0
}

///|
/// Decide whether it goes on, by what happened since this was last asked.
fn Place::look(self : Place) -> Unit {
  guard !self.is_gone() else { return }
  self.is_held = self.is_called
  self.is_called = false
  if self.spec.hums && self.is_held {
    self.is_awake = true
  }
  guard self.is_awake else { return }
  let is_over = if self.spec.hums {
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
  fades : Fades,
) -> Int32 {
  let { input, strip, .. } = self
  let fade = fades.hum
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
  let is_fading = self.spec.hums && (!self.is_held || self.level < fade)
  let { is_leaving, .. } = self
  if strip.is_still() && !is_ducked && !is_fading && !is_leaving {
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
    if is_leaving {
      self.notice = (self.notice - 1).max(0)
      gain *= Float::from_int(self.notice) / Float::from_int(fades.notice)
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
/// The effects of one score. Each plays into one before it, or into one of a later score.
priv struct PlacedScore {
  program : @read.Program?
  sections : ReadOnlyArray[Int32]
  places : FixedArray[Place]
}

///|
let nothing_placed : PlacedScore = { program: None, sections: [], places: [], }

///|
/// In samples.
#valtype
priv struct Fades {
  /// One that hums starts and stops in so long.
  hum : Int32
  /// One that has to give way goes in so long.
  notice : Int32
}

///|
const HUM_FADE_SECONDS : Double = 0.005

///|
const NOTICE_SECONDS : Double = 0.05

///|
/// How many effects can ring out when their score is over, as many as a score can have, and
/// how many sounds.
const RINGING_LIMIT : Int32 = 64

///|
/// Seconds of one ear or one voice that the sounds and effects of a text can remember. Those
/// sounds that ring out can as much again, and so can the effects. At 48 kHz that is 64 MB.
pub const MAX_PAST : Double = 348.0

///|
/// The effects of a scheduler: those of the score that plays, and those of earlier ones
/// that still ring out, which go on listening to their own scores.
priv struct Places {
  mut playing : PlacedScore
  /// The latest first.
  mut ringing : FixedArray[PlacedScore]
  fades : Fades
  /// What the score says to the place that is read, by control.
  said : FixedArray[@control.ControlValue]
  /// How often they are looked at, in samples. So nothing depends on the blocks of a
  /// host.
  period : Int32
  /// Samples since then.
  mut age : Int32
}

///|
fn Places::Places(ctx : @moondsp.DspContext) -> Places {
  let samples = seconds => (seconds * ctx.sample_rate.hz).to_int().max(1)
  {
    playing: nothing_placed,
    ringing: [],
    fades: { hum: samples(HUM_FADE_SECONDS), notice: samples(NOTICE_SECONDS), },
    said: FixedArray::make(controls.length(), @control.ControlValue::absent()),
    period: ctx.block_size,
    age: 0,
  }
}

///|
let no_send : @moondsp.MutStereoView = @moondsp.MutStereoView::empty()

///|
let no_scores : FixedArray[PlacedScore] = []

///|
fn Places::is_empty(self : Places) -> Bool {
  self.playing.places.is_empty() && self.ringing.is_empty()
}

///|
/// Without effects.
fn Places::clear(self : Places) -> Unit {
  self.playing = nothing_placed
  self.ringing = no_scores
  self.age = 0
}

///|
/// Play the same score again, with nothing of the past.
fn Places::reset(self : Places) -> Unit {
  self.ringing = no_scores
  for place in self.playing.places {
    place.reset()
  }
  self.age = 0
}

///|
/// Whether anything of the past of one can still be heard.
fn Places::may_sound(self : Places) -> Bool {
  self.playing.may_sound() || self.ringing.any(score => score.may_sound())
}

///|
fn PlacedScore::may_sound(self : PlacedScore) -> Bool {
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
/// What the notes go into that the score sends to its effect `number`, or -1.
fn Places::input(self : Places, number : Int32) -> @moondsp.PlaceInput? {
  if number < 0 {
    None
  } else {
    Some(self.playing.places[number].input)
  }
}

///|
/// The score reaches the part at `part`, -1 for a pattern without parts.
fn Places::play(self : Places, part : Int32) -> Unit {
  let { places, sections, .. } = self.playing
  guard !places.is_empty() else { return }
  let section = sections[part.max(0)]
  for place in places {
    if place.spec.section == section {
      place.is_called = true
    }
  }
}

///|
/// Take what the scores say at the moment `ahead` ticks after now, while `run` plays.
fn Places::follow(
  self : Places,
  reader : @read.PlaceReader,
  cursor : @read.ControlCursor,
  run : @read.Performance,
  ahead : Int64,
) -> Unit {
  self.follow_score(self.playing, reader, cursor, run, ahead)
  for score in self.ringing {
    self.follow_score(score, reader, cursor, run, ahead)
  }
}

///|
/// Take what one score says.
fn Places::follow_score(
  self : Places,
  score : PlacedScore,
  reader : @read.PlaceReader,
  cursor : @read.ControlCursor,
  run : @read.Performance,
  ahead : Int64,
) -> Unit {
  let { places, sections, program, } = score
  guard !places.is_empty() && program is Some(program) else { return }
  @read.read_at(reader, run, program, ahead)
  while true {
    let part = @read.next_part(reader)
    guard part >= 0 else { break }
    let section = sections[part]
    for place in places {
      if place.spec.section == section {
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
  let { playing, ringing, fades, .. } = self
  let mut sanitized = 0
  // One of an earlier score can play into one that goes on.
  for i in ringing.length()>..0 {
    sanitized += ringing[i].render(
      offset, count, output, reverb, delay, duck, fades,
    )
  }
  sanitized += playing.render(offset, count, output, reverb, delay, duck, fades)
  self.age += count
  if self.age >= self.period {
    self.age = 0
    playing.look()
    for score in ringing {
      score.look()
    }
  }
  sanitized
}

///|
fn PlacedScore::look(self : PlacedScore) -> Unit {
  for place in self.places {
    place.look()
  }
}

///|
fn PlacedScore::render(
  self : PlacedScore,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
  duck : ArrayView[Float],
  fades : Fades,
) -> Int32 {
  let { places, .. } = self
  let mut sanitized = 0
  for i in places.length()>..0 {
    let place = places[i]
    if place.is_gone() {
      place.is_awake = false
      place.input.empty()
      continue
    }
    if place.input.is_fed() {
      place.is_called = true
      place.is_awake = true
    }
    guard place.is_awake else { continue }
    sanitized += match place.into {
      None => place.render(output, reverb, delay, duck, offset, count, fades)
      // No effect can follow what is sent to the reverb or the delay.
      Some(outer) =>
        place.render(
          outer.input.feed(),
          no_send,
          no_send,
          duck,
          0,
          count,
          fades,
        )
    }
    place.input.empty()
  }
  sanitized
}

///|
/// Another score's effects for a scheduler, with all that they need to play.
priv struct PlaceChange {
  owner : PatternScheduler
  /// Those that it was prepared for.
  base : PlacedScore
  next : PlacedScore
  /// Those of `next` that play already, with what they are in it.
  kept : Array[(Place, PlaceSpec)]
}

///|
/// Prepare to play the effects of `program`. One that plays goes on if nobody touched it: if the
/// same call writes it, with the same sound, into the same. Does not touch what plays.
fn PatternScheduler::prepare_places(
  self : PatternScheduler,
  program : @read.Program,
  specs : PlaceSpecs,
) -> PlaceChange {
  let { written, sections, } = specs
  let { playing: base, fades, .. } = self.mix.places
  let kept = []
  let places : Array[Place] = []
  for spec in written {
    let into = if spec.into < 0 { None } else { Some(places[spec.into]) }
    let place = match
      base.places.iter().find_first(place => place.goes_on_as(spec, into)) {
      Some(place) => {
        kept.push((place, spec))
        place
      }
      None => Place(self.ctx, spec, into, fades)
    }
    places.push(place)
  }
  let next : PlacedScore = {
    program: Some(program),
    sections,
    places: FixedArray::from_array(places[:]),
  }
  { owner: self, base, next, kept, }
}

///|
/// Those that ring out from now on, the latest score first: all that do not go on, but for
/// what cannot be heard any more.
fn PlaceChange::ringing(self : PlaceChange) -> FixedArray[PlacedScore] {
  let { owner, base, kept, .. } = self
  let is_in = (places : Array[Place], place) => {
    places.any(each => physical_equal(each, place))
  }
  let goes_on = place => kept.any(each => physical_equal(each.0, place))
  let scores = [base, ..owner.mix.places.ringing.iter()]
  // What gave way takes all with it that played into it.
  let lost : Array[Place] = []
  for score in scores {
    for place in score.places {
      if place.is_gone() || (place.into is Some(outer) && is_in(lost, outer)) {
        lost.push(place)
      }
    }
  }
  let heard : Array[Place] = []
  for i in scores.length()>..0 {
    let { places, .. } = scores[i]
    for j in places.length()>..0 {
      let place = places[j]
      guard !goes_on(place) && !is_in(lost, place) else { continue }
      if place.is_awake ||
        owner.plays_into(place.input) ||
        heard.any(inner => {
          inner.into is Some(outer) && physical_equal(outer, place)
        }) {
        heard.push(place)
      }
    }
  }
  FixedArray::from_iter(
    scores
    .iter()
    .map(score => {
      ..score,
      places: FixedArray::from_iter(
        score.places.iter().filter(place => is_in(heard, place)),
      ),
    })
    .filter(score => !score.places.is_empty()),
  )
}

///|
/// Whether a note that sounds, or that is due at the next sample, plays into `input`.
fn PatternScheduler::plays_into(
  self : PatternScheduler,
  input : @moondsp.PlaceInput,
) -> Bool {
  let { pools, rows, carried, .. } = self.compiled
  pools.any(pool => pool.voices.plays_into(input)) ||
  rows[:carried]
  .iter()
  .any(row => row.into is Some(into) && physical_equal(into, input))
}

///|
/// How many reads those cost in a block that ring out.
fn PlaceChange::ringing_reads(self : PlaceChange) -> Int64 {
  let mut sum = 0L
  for score in self.ringing() {
    guard score.program is Some(program) else { continue }
    for place in score.places {
      sum += place.reads(program).to_int64()
    }
  }
  sum
}

///|
/// Let these be the effects from the next sample on, between two blocks.
fn PlaceChange::commit(self : PlaceChange) -> Unit {
  let { owner, base, next, kept, } = self
  let { places, .. } = owner.mix
  guard physical_equal(places.playing, base) else {
    abort("another score was taken since these effects were prepared")
  }
  let ringing = self.ringing()
  for each in kept {
    let (place, spec) = each
    place.spec = spec
  }
  places.playing = next
  places.ringing = ringing
  let mut count = 0
  let mut past = 0.0
  for score in ringing {
    for place in score.places {
      count += 1
      // For two ears.
      past += 2.0 * place.spec.patch.past()
      if count > RINGING_LIMIT || past > MAX_PAST {
        place.is_leaving = true
      }
    }
  }
}

///|
/// Tell the effects that have heard nothing yet what the score says now. The others hear it
/// where all are read, but a new one can sound before.
fn PatternScheduler::tell_new_places(self : PatternScheduler) -> Unit {
  let { mix: { places, .. }, compiled, .. } = self
  let { place_reader, cursor, run, .. } = compiled
  let { playing, .. } = places
  let new = FixedArray::from_iter(
    playing.places.iter().filter(place => !place.is_told),
  )
  places.follow_score(
    { ..playing, places: new, },
    place_reader,
    cursor,
    run,
    0L,
  )
}
