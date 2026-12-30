///|
/// A written effect of a score with its patch, ready to be played.
pub(all) struct PlayableEffect {
  id : @identity.EffectId
  patch : @moondsp.Patch[@moondsp.PatchControl]
  /// Whether it sounds by itself, so that it never comes to an end.
  sounds_by_itself : Bool
  /// The number of the one that it plays into, which is before it, or `None` for the mix.
  plays_into : Int32?
  section : Int32
  /// Its marks on the routes of the score.
  marks : ReadOnlyArray[Int32]
  inputs : ReadOnlyArray[ChangingInput]
  /// Whether anything that plays into it is in a room before it.
  hears_room : Bool
  /// How the delay before it is set, if anything that plays into it is in one.
  delay : @moondsp.StereoDelayConfig?
}

///|
/// The seconds that it remembers, of both ears, with what is before it.
pub fn PlayableEffect::past(self : PlayableEffect) -> Double {
  2.0 * self.patch.past() +
  spaces_past(room=self.hears_room, delay=self.delay is Some(_))
}

///|
/// A value in the brackets of an effect that is not one number: a control of its patch,
/// what reads it in the program, and what it is where the score leaves it out.
pub(all) struct ChangingInput {
  key : @moondsp.PatchControl
  reader : Int32
  usual : Double
}

///|
/// The effects of a score, in the order in which its routes number them, and the section
/// of each part, or one for a pattern.
pub(all) struct PlayableEffects {
  written : ReadOnlyArray[PlayableEffect]
  sections : ReadOnlyArray[Int32]
}

///|
/// Those of a score without effects.
pub let no_effects : PlayableEffects = { written: [], sections: [], }

///|
/// The note of the shapes in an effect: the last to end of all notes that go through it. It
/// is as long as it is written, whatever becomes of its voice.
priv struct SharedNote {
  mut is_held : Bool
  /// It ends at this tick, but not before this sample.
  mut end_tick : Int64
  mut earliest : Int64
  /// That, as a sample at the present tempo.
  mut deadline : Int64
}

///|
fn SharedNote::none() -> SharedNote {
  { is_held: false, end_tick: 0L, earliest: 0L, deadline: 0L, }
}

///|
fn SharedNote::retime(self : SharedNote, clock : @transport.Clock) -> Unit {
  self.deadline = clock.sample_at_tick(self.end_tick).max(self.earliest)
}

///|
fn SharedNote::reset(self : SharedNote) -> Unit {
  self.is_held = false
  self.end_tick = 0L
  self.earliest = 0L
}

///|
/// An effect that a score writes once after a phrase. All notes of the phrase go
/// through it together, and its past goes on when they are over.
priv struct Effect {
  /// What it is in the score that it listens to.
  mut playable : PlayableEffect
  /// One graph for each ear.
  left : @moondsp.PatchRuntime[@moondsp.PatchControl]
  right : @moondsp.PatchRuntime[@moondsp.PatchControl]
  /// The effect that it plays into, or the mix.
  plays_into : Effect?
  input : @moondsp.EffectFeed
  /// What is sent to them goes into it as well.
  spaces : Spaces
  /// The values in its brackets, in the order of `playable.inputs`.
  inputs : FixedArray[EffectControl]
  filters : FixedArray[EffectFilter]
  strip : Strip
  /// Of its shapes, if it has any.
  note : SharedNote?
  /// Whether the score has set its values.
  mut has_settings : Bool
  /// Otherwise it is silent, inside too, until something plays into it.
  mut is_awake : Bool
  /// Whether its section plays, or notes still sound in it. Otherwise its loops fade out.
  mut is_held : Bool
  /// Whether that was so at any time since the last `update_sleep`.
  mut was_held : Bool
  /// How much is heard of one that sounds by itself, in samples of its fade.
  mut fade_position : Int32
  /// Whether it has to give way to later ones.
  mut is_leaving : Bool
  /// How long it can still be heard once it is leaving.
  mut samples_left : Int32
}

///|
/// A control of the graphs of an effect, and its value.
priv struct EffectControl {
  left : @moondsp.ParamHandle[@moondsp.PatchControl]
  right : @moondsp.ParamHandle[@moondsp.PatchControl]
  mut value : Double
}

///|
/// A control of a filter behind an effect.
priv struct EffectFilter {
  control : EffectControl
  said_by : @control.Control
  usual : Double
}

///|
/// Not on the audio thread: it allocates all that the effect needs to play.
fn Effect::Effect(
  ctx : @moondsp.DspContext,
  playable : PlayableEffect,
  plays_into : Effect?,
  fades : Fades,
) -> Effect {
  let { patch, inputs, .. } = playable
  let left = @moondsp.PatchRuntime(patch, ctx, glides=true) catch {
    error => abort("an effect was not checked: \{error}")
  }
  let right = left.another()
  let control = (key, value) => {
    guard (left.control(key), right.control(key)) is (Some(left), Some(right)) else {
      abort("the patch of an effect has no control for a value")
    }
    EffectControl::{ left, right, value, }
  }
  let filters : Array[(@moondsp.PatchControl, @control.Control)] = [
    (LowpassCutoff, LowpassCutoff),
    (LowpassResonance, LowpassResonance),
    (HighpassCutoff, HighpassCutoff),
    (HighpassResonance, HighpassResonance),
  ]
  {
    playable,
    left,
    right,
    plays_into,
    input: @moondsp.EffectFeed(ctx),
    spaces: Spaces::missing(ctx, playable, made=Spaces::none()),
    inputs: FixedArray::from_iter(
      inputs.iter().map(each => control(each.key, each.usual)),
    ),
    filters: FixedArray::from_array(
      filters.filter_map(each => {
        let (key, said_by) = each
        patch
        .bindings()
        .default_value(key)
        .map(usual => EffectFilter::{
          control: control(key, usual),
          said_by,
          usual,
        })
      })[:],
    ),
    strip: Strip(),
    note: if patch.has_shapes() {
      Some(SharedNote::none())
    } else {
      None
    },
    has_settings: false,
    is_awake: false,
    is_held: true,
    was_held: false,
    fade_position: 0,
    is_leaving: false,
    samples_left: fades.leaving,
  }
}

///|
/// Whether it goes on as `next` of the next score, where that plays into `outer`. What stands
/// after it is of its patch if it changes what it sounds like.
fn Effect::goes_on_as(
  self : Effect,
  next : PlayableEffect,
  outer : Effect?,
) -> Bool {
  let goes_there = match (self.plays_into, outer) {
    (None, None) => true
    (Some(old), Some(new)) => physical_equal(old, new)
    _ => false
  }
  let old = self.playable
  goes_there &&
  old.id == next.id &&
  old.patch == next.patch &&
  // Its controls are told their values by their position.
  old.inputs.map(each => each.key) == next.inputs.map(each => each.key)
}

///|
/// How many reads it costs in a block at most, by the score that it listens to.
fn Effect::reads(self : Effect, program : @read.Program) -> Int32 {
  let { marks, inputs, .. } = self.playable
  @read.effect_reads(program, marks, inputs.map(each => each.reader))
}

///|
fn Effect::apply(self : Effect, control : EffectControl) -> Unit {
  // One that the graph refuses keeps its last value, as in a voice.
  ignore(self.left.set_handle(control.left, control.value))
  ignore(self.right.set_handle(control.right, control.value))
}

///|
fn Effect::set(self : Effect, control : EffectControl, value : Double) -> Unit {
  if control.value != value {
    control.value = value
    self.apply(control)
  }
}

///|
/// Take what the score says to it at the moment that `reader` reads. While nothing
/// plays that leads to it, it keeps what it was told before. `said` is scratch.
fn Effect::follow(
  self : Effect,
  reader : @read.EffectReader,
  said : @read.Controls,
  period : Int32,
) -> Unit {
  let { marks, inputs, .. } = self.playable
  guard @read.sounding_mark(reader, marks) is Some(mark) else { return }
  for i, control in self.inputs {
    let { reader: number, usual, .. } = inputs[i]
    let value = @read.effect_setting(reader, mark, number)
    self.set(control, value.unwrap_or(usual))
  }
  said.read_effect(reader, mark)
  for filter in self.filters {
    let { control, said_by, usual, } = filter
    self.set(control, said[said_by].unwrap_or(usual))
  }
  // Nothing is heard of one that sleeps, so it need not go there in a line.
  let period = if self.has_settings && self.is_awake { period } else { 0 }
  self.strip.go_to(said, period)
  self.has_settings = true
}

///|
/// Forget the past, but not what the score said, nor what is on its way to it.
fn Effect::sleep(self : Effect) -> Unit {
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
  self.fade_position = 0
}

///|
/// Forget what the score said too.
fn Effect::reset(self : Effect) -> Unit {
  for i, control in self.inputs {
    control.value = self.playable.inputs[i].usual
  }
  for filter in self.filters {
    filter.control.value = filter.usual
  }
  self.strip.reset()
  self.sleep()
  self.spaces.reset()
  self.input.empty()
  if self.note is Some(note) {
    note.reset()
  }
  self.has_settings = false
  self.is_held = true
  self.was_held = false
}

///|
/// The seconds that it remembers, with a room and a delay that it heard before a change of
/// the text and hears no more.
fn Effect::past(self : Effect) -> Double {
  let { room, delay, } = self.spaces
  2.0 * self.playable.patch.past() +
  spaces_past(room=room is Some(_), delay=delay is Some(_))
}

///|
/// Whether anything of the past, in it or on its way to it, can still be heard.
fn Effect::may_sound(self : Effect) -> Bool {
  self.is_awake || self.spaces.may_sound()
}

///|
/// Whether it gave way.
fn Effect::is_gone(self : Effect) -> Bool {
  self.samples_left == 0
}

///|
/// Something plays into it from now on. That is not to be turned down by the end of what
/// played before.
fn Effect::hold(self : Effect) -> Unit {
  self.was_held = true
  if !self.is_held {
    self.is_held = true
    self.left.release_loops(false)
    self.right.release_loops(false)
  }
}

///|
/// A note that starts now goes through it, and through those that it plays into. The note
/// ends at `end_tick`, but not before the sample `earliest`.
fn Effect::start_note(
  self : Effect,
  end_tick : Int64,
  earliest : Int64,
  clock : @transport.Clock,
) -> Unit {
  if self.note is Some(note) {
    note.is_held = true
    note.end_tick = note.end_tick.max(end_tick)
    note.earliest = note.earliest.max(earliest)
    note.retime(clock)
    self.left.hold_shapes(true)
    self.right.hold_shapes(true)
  }
  if self.plays_into is Some(outer) {
    outer.start_note(end_tick, earliest, clock)
  }
}

///|
/// End its note if that is due at the sample `at`. Gives when it is due, if that is before
/// `stop`, or else `stop`.
fn Effect::next_deadline(self : Effect, at : Int64, stop : Int64) -> Int64 {
  guard self.note is Some(note) && note.is_held else { return stop }
  guard note.deadline <= at else { return stop.min(note.deadline) }
  note.is_held = false
  self.left.hold_shapes(false)
  self.right.hold_shapes(false)
  stop
}

///|
/// Decide whether it sleeps, by what happened since this was last decided.
fn Effect::update_sleep(self : Effect) -> Unit {
  guard !self.is_gone() else { return }
  self.spaces.update_sleep()
  self.is_held = self.was_held
  self.was_held = false
  if self.playable.sounds_by_itself && self.is_held {
    self.is_awake = true
  }
  guard self.is_awake else { return }
  let is_over = if self.playable.sounds_by_itself {
    !self.is_held && self.fade_position == 0
  } else if self.note is Some(_) && self.is_held {
    // The next note can open a shape, and what goes on behind it is heard then.
    false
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
fn Effect::render(
  self : Effect,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
  duck : ArrayView[Float],
  offset : Int32,
  count : Int32,
  fades : Fades,
) -> Int32 {
  let { input, strip, .. } = self
  let fade = fades.start_and_stop
  let mut sanitized = input.dry.sanitize(count)
  let { left, right, } = input.dry.buffer()
  ignore(self.left.feed_buffers(left, left, count))
  ignore(self.right.feed_buffers(right, right, count))
  sanitized += self.left.last_sanitized_count() +
    self.right.last_sanitized_count()
  let left = self.left.output().left
  let right = self.right.output().right
  let out_l = output.left
  let out_r = output.right
  let is_ducked = duck.length() > 0 &&
    (strip.duck.now > 0.0 || strip.duck.goal > 0.0)
  let is_fading = self.playable.sounds_by_itself &&
    (!self.is_held || self.fade_position < fade)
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
      self.fade_position = (self.fade_position + step).max(0).min(fade)
      gain = Float::from_int(self.fade_position) / Float::from_int(fade)
    }
    if is_leaving {
      self.samples_left = (self.samples_left - 1).max(0)
      gain *= Float::from_int(self.samples_left) /
        Float::from_int(fades.leaving)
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
priv struct ScoreEffects {
  program : @read.Program?
  sections : ReadOnlyArray[Int32]
  effects : FixedArray[Effect]
}

///|
let without_effects : ScoreEffects = {
  program: None,
  sections: [],
  effects: [],
}

///|
/// In samples.
#valtype
priv struct Fades {
  /// One that sounds by itself starts and stops in so long.
  start_and_stop : Int32
  /// One that has to give way goes in so long.
  leaving : Int32
}

///|
const FADE_SECONDS : Double = 0.005

///|
const LEAVING_SECONDS : Double = 0.05

///|
/// How many effects can ring out when their score is over, as many as a score can have, and
/// how many sounds.
const RINGING_LIMIT : Int32 = 64

///|
/// The effects of a scheduler: those of the score that plays, and those of earlier ones
/// that still ring out, which go on listening to their own scores.
priv struct Effects {
  mut playing : ScoreEffects
  /// The latest first.
  mut ringing : FixedArray[ScoreEffects]
  fades : Fades
  /// What the score says to the effect that is read, by control.
  said : @read.Controls
  /// How often their sleep is updated, in samples. So nothing depends on the blocks of a
  /// host.
  period : Int32
  /// Samples since then.
  mut age : Int32
}

///|
fn Effects::Effects(ctx : @moondsp.DspContext) -> Effects {
  let samples = seconds => (seconds * ctx.sample_rate.hz).to_int().max(1)
  {
    playing: without_effects,
    ringing: [],
    fades: {
      start_and_stop: samples(FADE_SECONDS),
      leaving: samples(LEAVING_SECONDS),
    },
    said: @read.Controls(),
    period: ctx.block_size,
    age: 0,
  }
}

///|
let no_send : @moondsp.MutStereoView = @moondsp.MutStereoView::empty()

///|
let no_scores : FixedArray[ScoreEffects] = []

///|
fn Effects::is_empty(self : Effects) -> Bool {
  self.playing.effects.is_empty() && self.ringing.is_empty()
}

///|
/// Play the same score again, with nothing of the past.
fn Effects::reset(self : Effects) -> Unit {
  self.ringing = no_scores
  for effect in self.playing.effects {
    effect.reset()
  }
  self.age = 0
}

///|
/// Whether anything of the past of one can still be heard.
fn Effects::may_sound(self : Effects) -> Bool {
  self.playing.may_sound() || self.ringing.any(score => score.may_sound())
}

///|
fn ScoreEffects::may_sound(self : ScoreEffects) -> Bool {
  self.effects.any(effect => effect.may_sound())
}

///|
/// Those of earlier scores too, as there is one tempo.
fn Effects::set_tempo(self : Effects, bpm : @moondsp.Bpm) -> Unit {
  self.playing.set_tempo(bpm)
  for score in self.ringing {
    score.set_tempo(bpm)
  }
}

///|
fn ScoreEffects::set_tempo(self : ScoreEffects, bpm : @moondsp.Bpm) -> Unit {
  for effect in self.effects {
    effect.spaces.set_tempo(bpm)
  }
}

///|
fn Effects::retime(self : Effects, clock : @transport.Clock) -> Unit {
  self.playing.retime(clock)
  for score in self.ringing {
    score.retime(clock)
  }
}

///|
fn ScoreEffects::retime(self : ScoreEffects, clock : @transport.Clock) -> Unit {
  for effect in self.effects {
    if effect.note is Some(note) {
      note.retime(clock)
    }
  }
}

///|
/// As `Effect::next_deadline`, for all of them.
fn Effects::next_deadline(self : Effects, at : Int64, stop : Int64) -> Int64 {
  let mut next = self.playing.next_deadline(at, stop)
  for score in self.ringing {
    next = score.next_deadline(at, next)
  }
  next
}

///|
fn ScoreEffects::next_deadline(
  self : ScoreEffects,
  at : Int64,
  stop : Int64,
) -> Int64 {
  let mut next = stop
  for effect in self.effects {
    next = effect.next_deadline(at, next)
  }
  next
}

///|
/// Whether the note of one is still to end.
fn Effects::hold_notes(self : Effects) -> Bool {
  self.playing.hold_notes() || self.ringing.any(score => score.hold_notes())
}

///|
fn ScoreEffects::hold_notes(self : ScoreEffects) -> Bool {
  self.effects.any(effect => effect.note is Some(note) && note.is_held)
}

///|
/// How many of `frames` can be rendered at once. All others end where their sleep is updated.
fn Effects::slice(self : Effects, frames : Int32) -> Int32 {
  if self.is_empty() {
    frames
  } else {
    frames.min(self.period - self.age)
  }
}

///|
/// The score reaches `part`, or plays its pattern, which has no parts.
fn Effects::play(self : Effects, part : Int32?) -> Unit {
  let { effects, sections, .. } = self.playing
  guard !effects.is_empty() else { return }
  let section = sections[part.unwrap_or(0)]
  for effect in effects {
    if effect.playable.section == section {
      effect.hold()
    }
  }
}

///|
/// Take what the scores say at the moment `ahead` ticks after now, while `run` plays.
fn Effects::follow(
  self : Effects,
  reader : @read.EffectReader,
  run : @read.Performance,
  ahead : Int64,
) -> Unit {
  self.follow_score(self.playing, reader, run, ahead)
  for score in self.ringing {
    self.follow_score(score, reader, run, ahead)
  }
}

///|
/// Take what one score says.
fn Effects::follow_score(
  self : Effects,
  score : ScoreEffects,
  reader : @read.EffectReader,
  run : @read.Performance,
  ahead : Int64,
) -> Unit {
  let { effects, sections, program, } = score
  guard !effects.is_empty() && program is Some(program) else { return }
  @read.read_at(reader, run, program, ahead)
  while @read.next_part(reader) is Some(part) {
    let section = sections[part]
    for effect in effects {
      if effect.playable.section == section {
        effect.follow(reader, self.said, self.period)
      }
    }
  }
}

///|
/// What voices added to their inputs goes through the effects, from the inside out, and
/// is added to `output` and the two sends. At most `slice` samples. Counts what was not
/// finite.
fn Effects::render(
  self : Effects,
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
    playing.update_sleep()
    for score in ringing {
      score.update_sleep()
    }
  }
  sanitized
}

///|
fn ScoreEffects::update_sleep(self : ScoreEffects) -> Unit {
  for effect in self.effects {
    effect.update_sleep()
  }
}

///|
fn ScoreEffects::render(
  self : ScoreEffects,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
  duck : ArrayView[Float],
  fades : Fades,
) -> Int32 {
  let { effects, .. } = self
  let mut sanitized = 0
  for i in effects.length()>..0 {
    let effect = effects[i]
    if effect.is_gone() {
      effect.is_awake = false
      effect.spaces.reset()
      effect.input.empty()
      continue
    }
    sanitized += effect.spaces.render(effect.input, count)
    if effect.input.is_fed() {
      effect.hold()
      effect.is_awake = true
    }
    guard effect.is_awake else { continue }
    sanitized += match effect.plays_into {
      None => effect.render(output, reverb, delay, duck, offset, count, fades)
      Some(outer) =>
        effect.render(
          outer.input.dry.feed(),
          effect.strip.reverb.sent_to(outer.input.reverb),
          effect.strip.delay.sent_to(outer.input.delay),
          duck,
          0,
          count,
          fades,
        )
    }
    effect.input.empty()
  }
  sanitized
}

///|
/// Another score's effects for a scheduler, with all that they need to play.
priv struct EffectChange {
  owner : PatternScheduler
  next : ScoreEffects
  /// Those of `next` that play already, with what they are in it.
  kept : Array[KeptEffect]
}

///|
/// An effect that goes on.
priv struct KeptEffect {
  effect : Effect
  /// What it is in the next score.
  playable : PlayableEffect
  /// What it does not hear yet.
  spaces : Spaces
}

///|
/// Prepare to play the effects of `program`. One that plays goes on if nobody touched it: if the
/// same call writes it, with the same sound, into the same. Does not touch what plays.
fn PatternScheduler::prepare_effects(
  self : PatternScheduler,
  program : @read.Program,
  next : PlayableEffects,
  between~ : () -> Unit = () => (),
) -> EffectChange {
  let { written, sections, } = next
  let { playing, fades, .. } = self.mix.effects
  let kept = []
  let effects : Array[Effect] = []
  for each in written {
    let outer = each.plays_into.map(outer => effects[outer])
    let effect = match
      playing.effects
      .iter()
      .find_first(effect => effect.goes_on_as(each, outer)) {
      Some(effect) => {
        let spaces = Spaces::missing(self.ctx, each, made=effect.spaces)
        kept.push({ effect, playable: each, spaces, })
        effect
      }
      None => {
        let effect = Effect(self.ctx, each, outer, fades)
        between()
        effect
      }
    }
    effects.push(effect)
  }
  let next : ScoreEffects = {
    program: Some(program),
    sections,
    effects: FixedArray::from_array(effects[:]),
  }
  { owner: self, next, kept, }
}

///|
/// Those that ring out from now on, the latest score first: all that do not go on, but for
/// what cannot be heard any more.
fn EffectChange::ringing(self : EffectChange) -> FixedArray[ScoreEffects] {
  let { owner, kept, .. } = self
  let { playing, ringing, .. } = owner.mix.effects
  let goes_on = effect => kept.any(each => physical_equal(each.effect, effect))
  let scores = [playing, ..ringing.iter()]
  let heard : Array[Effect] = []
  for i in scores.length()>..0 {
    let { effects, .. } = scores[i]
    for j in effects.length()>..0 {
      let effect = effects[j]
      guard !goes_on(effect) && !effect.is_gone() else { continue }
      if effect.may_sound() ||
        owner.plays_into(effect) ||
        heard.any(inner => {
          inner.plays_into is Some(outer) && physical_equal(outer, effect)
        }) {
        heard.push(effect)
      }
    }
  }
  FixedArray::from_iter(
    scores
    .iter()
    .map(score => {
      ..score,
      effects: FixedArray::from_iter(
        score.effects
        .iter()
        .filter(effect => heard.any(each => physical_equal(each, effect))),
      ),
    })
    .filter(score => !score.effects.is_empty()),
  )
}

///|
/// Whether a note that sounds, or that is due at the next sample, plays into `effect`.
fn PatternScheduler::plays_into(
  self : PatternScheduler,
  effect : Effect,
) -> Bool {
  let { pools, rows, carried, .. } = self.compiled
  pools.any(pool => pool.voices.plays_into(effect.input)) ||
  rows[:carried]
  .iter()
  .any(row => row.plays_into is Some(other) && physical_equal(other, effect))
}

///|
/// How many reads those cost in a block that ring out.
fn EffectChange::ringing_reads(self : EffectChange) -> Int64 {
  let mut sum = 0L
  for score in self.ringing() {
    guard score.program is Some(program) else { continue }
    for effect in score.effects {
      sum += effect.reads(program).to_int64()
    }
  }
  sum
}

///|
/// Let these be the effects from the next sample on, between two blocks.
fn EffectChange::commit(self : EffectChange) -> Unit {
  let { owner, next, kept, } = self
  let { effects, .. } = owner.mix
  let ringing = self.ringing()
  for each in kept {
    let { effect, playable, spaces, } = each
    effect.playable = playable
    effect.spaces.take(spaces, playable)
  }
  effects.playing = next
  effects.ringing = ringing
  let mut count = 0
  let mut past = 0.0
  for score in ringing {
    for effect in score.effects {
      count += 1
      past += effect.past()
      if count > RINGING_LIMIT || past > @graph.MAX_PAST {
        effect.is_leaving = true
      }
    }
  }
}

///|
/// Tell the effects that have heard nothing yet what the score says now. The others hear it
/// where all are read, but a new one can sound before.
fn PatternScheduler::tell_new_effects(self : PatternScheduler) -> Unit {
  let { mix: { effects, .. }, compiled, .. } = self
  let { effect_reader, run, .. } = compiled
  let { playing, .. } = effects
  let new = FixedArray::from_iter(
    playing.effects.iter().filter(effect => !effect.has_settings),
  )
  effects.follow_score(
    { ..playing, effects: new, },
    effect_reader,
    run,
    self.clock.tick(),
  )
}
