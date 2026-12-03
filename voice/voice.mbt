///|
using @dsp {type AudioBuffer, type DspContext}

///|
using @graph {
  type BoundTarget,
  type BoundTemplate,
  type ControlBatch,
  type ControlBindingMap,
  type ControlSlot,
  type Dsp,
  type GraphRejection,
  type NoteControls,
}

///|
#derive(Eq, Debug)
pub(all) enum VoiceState {
  Idle
  Active
  Releasing
}

///|
pub extend VoiceState with Eq::{not_equal, equal}

///|
pub extend VoiceState with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for VoiceState with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceState with Show::{to_string, output}

///|
/// Generation-tagged voice handle: a slot index and the slot's generation,
/// packed in one value, so writing one allocates nothing.
/// WHY generation counter: slot indices are reused after voice stealing.
/// Without a generation tag, a stale handle from a stolen note could
/// accidentally gate_off or pan the wrong voice occupying that slot.
/// Every note_on increments the slot's generation; all operations compare
/// the handle's generation against the slot's current generation.
#derive(Eq, Debug)
struct VoiceHandle(Int64)

///|
pub extend VoiceHandle with Eq::{not_equal, equal}

///|
pub extend VoiceHandle with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for VoiceHandle with fn output(self, logger) {
  logger.write_string(
    "VoiceHandle(slot=\{self.slot()}, generation=\{self.generation()})",
  )
}

///|
pub extend VoiceHandle with Show::{to_string, output}

///|
/// The handle of `generation` of slot `slot`.
pub fn VoiceHandle::from_parts(
  slot~ : Int32,
  generation~ : Int32,
) -> VoiceHandle {
  VoiceHandle(
    (slot.to_int64() << 32) |
    generation.reinterpret_as_uint().to_uint64().reinterpret_as_int64(),
  )
}

///|
/// The slot of the pool the handle's voice plays on.
pub fn VoiceHandle::slot(self : VoiceHandle) -> Int32 {
  (self.0 >> 32).to_int()
}

///|
/// The slot's generation when the handle's note started.
pub fn VoiceHandle::generation(self : VoiceHandle) -> Int32 {
  self.0.to_int()
}

///|
/// Failure modes for VoicePool construction and template replacement.
#derive(Eq, Debug)
pub(all) suberror VoicePoolError {
  InvalidMaxVoices
  /// An envelope the template's output reaches that no gate binding names,
  /// so no note would open or close it.
  UngatedEnvelope(String)
  CompileRejected
}

///|
pub extend VoicePoolError with Eq::{not_equal, equal}

///|
pub extend VoicePoolError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for VoicePoolError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoicePoolError with Show::{to_string, output}

///|
/// Why a voice control changes nothing. Returning one allocates nothing; the
/// pool's `last_rejection` names the handle, key, target and value.
#derive(Debug, Eq)
pub(all) enum VoiceControlError {
  /// The handle's voice was stolen, or no longer sounds.
  InvalidVoiceHandle
  /// The voice's graph refused a control.
  Graph
  /// A voice-frame parameter set directly to a value outside its range.
  InvalidFrameValue
}

///|
pub extend VoiceControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceControlError with Eq::{not_equal, equal}

///|
pub impl Show for VoiceControlError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceControlError with Show::{to_string, output}

///|
/// What a pool's last refused voice control was: its `last_rejection`, one
/// case for each `VoiceControlError`.
#derive(Debug, Eq)
pub(all) enum VoiceRejection {
  InvalidVoiceHandle(VoiceHandle)
  Graph(GraphRejection[@control.Control])
  InvalidFrameValue(@graph.VoiceParam, Double)
}

///|
pub extend VoiceRejection with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceRejection with Eq::{not_equal, equal}

///|
pub impl Show for VoiceRejection with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceRejection with Show::{to_string, output}

///|
/// Where a pool records its last refused voice control. It is made with the
/// pool, and a refusal overwrites it in place, allocating nothing: the
/// controls it keeps are a reference to existing ones.
priv struct Refusal {
  mut error : VoiceControlError?
  mut handle : VoiceHandle
  /// For a control a voice's note controls refused, those controls, which
  /// record why (`NoteControls::last_rejection`).
  mut controls : NoteControls[@control.Control]
  mut param : @graph.VoiceParam
  mut value : Double
}

///|
fn Refusal::Refusal(controls : NoteControls[@control.Control]) -> Refusal {
  { error: None, handle: VoiceHandle(0L), controls, param: Gain, value: 0.0, }
}

///|
/// Record that `handle` names no sounding voice.
fn Refusal::stale(self : Refusal, handle : VoiceHandle) -> VoiceControlError {
  self.handle = handle
  self.error = Some(InvalidVoiceHandle)
  InvalidVoiceHandle
}

///|
/// Record that `param`'s range does not hold `value`.
fn Refusal::frame(
  self : Refusal,
  param : @graph.VoiceParam,
  value : Double,
) -> VoiceControlError {
  self.param = param
  self.value = value
  self.error = Some(InvalidFrameValue)
  InvalidFrameValue
}

///|
/// Record that `controls` refused a control, and recorded why.
fn Refusal::refused_by(
  self : Refusal,
  controls : NoteControls[@control.Control],
) -> VoiceControlError {
  self.controls = controls
  self.error = Some(Graph)
  Graph
}

///|
/// The last recorded refusal, or `None` before the first. Allocates.
fn Refusal::details(self : Refusal) -> VoiceRejection? {
  guard self.error is Some(error) else { return None }
  let details : VoiceRejection = match error {
    InvalidVoiceHandle => InvalidVoiceHandle(self.handle)
    InvalidFrameValue => InvalidFrameValue(self.param, self.value)
    Graph => Graph(self.controls.last_rejection().unwrap())
  }
  Some(details)
}

///|
/// A graph prepared for one template, and what the voice playing it follows.
priv struct Voicing {
  template : BoundTemplate[@control.Control]
  graph : Dsp[@control.Control]
  /// The note's controls on `graph` and on its voice frame, keyed writes
  /// addressed by the slots of `template`.
  controls : NoteControls[@control.Control]
  /// `controls` for the values of followed buses, whose refusals are not the
  /// pool's.
  follows : NoteControls[@control.Control]
  /// The slot of each key of `template`, in key order.
  slots : FixedArray[ControlSlot]
  /// By slot of `template`: the bus the voice follows for that key, if any,
  /// a function of exact time `num / den` in the caller's clock (ADR-0019
  /// Decisions 1 and 9).
  readers : FixedArray[((Int64, Int64) -> @control.ControlValue)?]
  /// By slot: the value last applied from that slot's bus, absent until its
  /// note starts.
  lasts : FixedArray[@control.ControlValue]
}

///|
fn Voicing::Voicing(
  template : BoundTemplate[@control.Control],
  slots : FixedArray[ControlSlot],
  context : DspContext,
) -> Voicing raise VoicePoolError {
  let graph = Dsp::compile(template, context) catch {
    _ => raise VoicePoolError::CompileRejected
  }
  let controls = graph.note_controls()
  {
    template,
    graph,
    controls,
    follows: controls.addressed_by(template),
    slots,
    readers: FixedArray::make(slots.length(), None),
    lasts: FixedArray::make(slots.length(), @control.ControlValue::absent()),
  }
}

///|
/// Whether a template binds all four envelope keys, so a held note's gate
/// lasts its attack and hold.
priv enum Envelope {
  /// Some envelope key is unbound: a note's gate is its event's.
  Partial
  /// All four are bound; the attack a held note takes when it gives none.
  Full(Double)
}

///|
fn Envelope::of(bindings : ControlBindingMap[@control.Control]) -> Envelope {
  match bindings.default_value(Attack) {
    Some(attack) if bindings.default_value(Decay) is Some(_) &&
      bindings.default_value(Sustain) is Some(_) &&
      bindings.default_value(Release) is Some(_) => Full(attack)
    _ => Partial
  }
}

///|
priv struct VoiceSlot {
  /// Its position in the pool, which handles carry.
  index : Int32
  /// What the slot's current or last note plays.
  mut playing : Voicing
  /// What its next note plays, prepared for the pool's template; `playing`
  /// once a note claims the slot.
  mut prepared : Voicing
  /// `playing.controls` addressed by the slots of the pool's template, which
  /// a staged batch names.
  mut addressed : NoteControls[@control.Control]
  mut state : VoiceState
  mut generation : Int32
  mut allocation_order : Int32
  mono_buffer : AudioBuffer
}

///|
fn VoiceSlot::VoiceSlot(
  index : Int32,
  block_size : Int32,
  voicing : Voicing,
) -> VoiceSlot {
  {
    index,
    playing: voicing,
    prepared: voicing,
    addressed: voicing.controls,
    state: VoiceState::Idle,
    generation: 0,
    allocation_order: 0,
    mono_buffer: AudioBuffer::filled(block_size),
  }
}

///|
fn VoiceSlot::is_handle_valid(self : VoiceSlot, handle : VoiceHandle) -> Bool {
  handle.generation() == self.generation
}

///|
/// A polyphonic pool of voices playing one bound template: a note opens
/// every gate the template binds and sets each bound key's targets from its
/// onset value; its release closes them.
pub struct VoicePool {
  priv slots : FixedArray[VoiceSlot]
  priv mut template : BoundTemplate[@control.Control]
  priv mut envelope : Envelope
  /// A note's onset values, staged by the slots of `template`.
  priv mut onset : ControlBatch[@control.Control]
  priv context : DspContext
  priv mut next_allocation_order : Int32
  priv mut last_sanitized_count : Int32
  /// Why the last voice control it refused was refused.
  priv refusal : Refusal
}

///|
/// Graphs for `count` voices of `template`, which must gate every envelope
/// its output reaches.
fn prepare_voicings(
  template : BoundTemplate[@control.Control],
  context : DspContext,
  count : Int32,
) -> Array[Voicing] raise VoicePoolError {
  let bindings = template.bindings().in_order()
  for node in template.graph().adsr_nodes() {
    let gated = for binding in bindings {
      if binding.1 is Gate(gate) && gate.node() == node {
        break true
      }
    } nobreak {
      false
    }
    guard gated else { raise UngatedEnvelope(node) }
  }
  let keys = template.bindings().keys()
  let slots = FixedArray::makei(keys.length(), index => {
    template.slot(keys[index]).unwrap()
  })
  let voicings = []
  for _ in 0..<count {
    voicings.push(Voicing(template, slots, context))
  }
  voicings
}

///|
/// A pool of `max_voices` voices of `template`, each with its graph
/// compiled, so starting a note never compiles. Raises when `max_voices` is
/// not positive, an envelope the output reaches has no gate binding, or the
/// template does not compile.
pub fn VoicePool::VoicePool(
  template : BoundTemplate[@control.Control],
  context : DspContext,
  max_voices~ : Int32 = 32,
) -> VoicePool raise VoicePoolError {
  if max_voices <= 0 {
    raise VoicePoolError::InvalidMaxVoices
  }
  let voicings = prepare_voicings(template, context, max_voices)
  let block_size = context.block_size()
  {
    slots: FixedArray::makei(max_voices, i => {
      VoiceSlot(i, block_size, voicings[i])
    }),
    template,
    envelope: Envelope::of(template.bindings()),
    onset: ControlBatch(template.bindings().keys().length()),
    context,
    next_allocation_order: 0,
    last_sanitized_count: 0,
    refusal: Refusal(voicings[0].controls),
  }
}

///|
/// Play `template` from the next note on, with every voice's graph compiled
/// now; sounding voices finish on the template they play. Raises as the
/// constructor does, changing nothing.
pub fn VoicePool::set_template(
  self : VoicePool,
  template : BoundTemplate[@control.Control],
) -> Unit raise VoicePoolError {
  let voicings = prepare_voicings(template, self.context, self.slots.length())
  for index, slot in self.slots {
    slot.prepared = voicings[index]
    if slot.state is VoiceState::Idle {
      slot.playing = voicings[index]
      slot.addressed = voicings[index].controls
    } else {
      slot.addressed = slot.playing.controls.addressed_by(template)
    }
  }
  self.template = template
  self.envelope = Envelope::of(template.bindings())
  self.onset = ControlBatch(template.bindings().keys().length())
}

///|
/// The slot of `key` in this pool's template, or `None` when it does not bind
/// `key`. A staged batch for this pool's voices names these slots;
/// `set_template` gives the pool new ones.
pub fn VoicePool::slot(
  self : VoicePool,
  key : @control.Control,
) -> ControlSlot? {
  self.template.slot(key)
}

///|
/// Mark the waveforms this pool's sounding voices play in a scan of their
/// sample store (`SampleStore::begin_scan`, ADR-0026). An idle voice plays
/// nothing until it is reset for its next note, so it marks nothing.
/// Allocates nothing.
pub fn VoicePool::mark_samples(self : VoicePool) -> Unit {
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.playing.graph.mark_samples()
    }
  }
}

///|
/// The slot of the `index`-th bus the voice behind `handle` follows, among
/// the slots of the template it plays, or -1.
fn VoicePool::followed(
  self : VoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> Int32 {
  guard self.sounding_slot(handle) is Some(slot) && index >= 0 else {
    return -1
  }
  let readers = slot.playing.readers
  let mut seen = 0
  for followed in 0..<readers.length() {
    if readers[followed] is Some(_) {
      if seen == index {
        return followed
      }
      seen += 1
    }
  }
  -1
}

///|
/// The key of the `index`-th bus the voice behind `handle` follows, in the
/// order the template it plays binds their keys, while it sounds, release
/// included; `None` past the last, once the voice is idle, or for a stale
/// handle.
pub fn VoicePool::followed_key(
  self : VoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> @control.Control? {
  let followed = self.followed(handle, index)
  guard followed >= 0 else { return None }
  Some(self.slots[handle.slot()].playing.template.bindings().keys()[followed])
}

///|
/// The reader of the `index`-th bus the voice behind `handle` follows, as
/// `followed_key` orders them.
pub fn VoicePool::followed_reader(
  self : VoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> ((Int64, Int64) -> @control.ControlValue)? {
  let followed = self.followed(handle, index)
  guard followed >= 0 else { return None }
  self.slots[handle.slot()].playing.readers[followed]
}

///|
/// `key`'s onset value: a held note's decay is 0 and its sustain 1.
fn[C : @control.ControlSource] onset_value(
  controls : C,
  key : @control.Control,
  held : Bool,
) -> @control.ControlValue {
  match key {
    Decay if held => @control.ControlValue::of(0.0)
    Sustain if held => @control.ControlValue::of(1.0)
    _ => controls.value(key)
  }
}

///|
/// Start a voice from a note's controls, or change nothing. Each bound key's
/// onset value sets its targets in binding order, converted through their
/// units; keys this pool does not bind are ignored. Every gate the template
/// binds then opens, whatever its key, and no onset value moves a gate.
///
/// `None` when the voice starts: its handle is written to `handle`.
/// Otherwise `Graph`, with `last_rejection` naming the first target, in
/// binding order, whose domain does not hold its onset value; no voice is
/// claimed nor `handle` written.
///
/// Each key whose value varies keeps following it while the voice sounds,
/// unless the key is fixed at onset (`Control::follows`); `update_follows`
/// applies it. Allocates nothing when `controls` reads without allocating.
pub fn[C : @control.ControlSource] VoicePool::note_on(
  self : VoicePool,
  controls : C,
  handle : Ref[VoiceHandle],
) -> VoiceControlError? {
  let held = self.holds(controls)
  let slot = self.slots[self.find_slot()]
  let voicing = slot.prepared
  let keys = voicing.template.bindings().keys()
  let onset = self.onset
  onset.clear()
  for index in 0..<keys.length() {
    let value = onset_value(controls, keys[index], held)
    if !value.is_absent() {
      onset.push(voicing.slots[index], value.unwrap_or(0.0))
    }
  }
  if voicing.controls.onset(onset) is Some(_) {
    return Some(self.refusal.refused_by(voicing.controls))
  }
  slot.begin()
  for index in 0..<keys.length() {
    let key = keys[index]
    if key.follows() {
      voicing.readers[index] = controls.reader(key)
      voicing.lasts[index] = controls.value(key)
    }
  }
  self.activate(slot)
  handle.val = VoiceHandle::from_parts(
    slot=slot.index,
    generation=slot.generation,
  )
  None
}

///|
/// Apply each sounding voice's followed values at exact time `num / den`
/// (`den > 0`), only where they changed. A value some target of its key
/// refuses is not applied: the targets keep their last value. Allocates
/// nothing.
pub fn VoicePool::update_follows(
  self : VoicePool,
  num : Int64,
  den : Int64,
) -> Unit {
  for slot in self.slots {
    guard !(slot.state is VoiceState::Idle) else { continue }
    let voicing = slot.playing
    for index in 0..<voicing.readers.length() {
      guard voicing.readers[index] is Some(read) else { continue }
      let value = read(num, den)
      guard !value.is_absent() && value != voicing.lasts[index] else {
        continue
      }
      voicing.lasts[index] = value
      ignore(voicing.follows.write(voicing.slots[index], value.unwrap_or(0.0)))
    }
  }
}

///|
/// Release the voice behind `handle`, closing every gate its template binds;
/// `None` when it releases, otherwise why not, with the details in
/// `last_rejection`. Allocates nothing, so a host may call it on the audio
/// thread.
pub fn VoicePool::note_off(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceControlError? {
  guard self.sounding_slot(handle) is Some(slot) else {
    return Some(self.refusal.stale(handle))
  }
  slot.playing.controls.release()
  slot.state = VoiceState::Releasing
  None
}

///|
/// Silence the voice behind `handle` at once; `None` when it stops,
/// otherwise why not. Allocates nothing.
pub fn VoicePool::kill(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceControlError? {
  guard self.sounding_slot(handle) is Some(slot) else {
    return Some(self.refusal.stale(handle))
  }
  slot.playing.graph.reset_runtime_state()
  slot.state = VoiceState::Idle
  None
}

///|
pub fn VoicePool::note_off_all(self : VoicePool) -> Unit {
  for slot in self.slots {
    if slot.state is VoiceState::Active {
      slot.playing.controls.release()
      slot.state = VoiceState::Releasing
    }
  }
}

///|
pub fn VoicePool::kill_all(self : VoicePool) -> Unit {
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.playing.graph.reset_runtime_state()
      slot.state = VoiceState::Idle
    }
  }
}

///|
/// Set voice-frame parameter `param` of the voice behind `handle` to
/// `value`, or change nothing when its range does not hold `value`.
fn VoicePool::set_voice_frame(
  self : VoicePool,
  handle : VoiceHandle,
  param : @graph.VoiceParam,
  value : Double,
) -> VoiceControlError? {
  guard self.resolve_slot(handle) is Some(slot) else {
    return Some(self.refusal.stale(handle))
  }
  if slot.playing.controls.frame().set(param, value) is Some(_) {
    return Some(self.refusal.frame(param, value))
  }
  None
}

///|
/// Set this voice's pan, from -1 (left) to 1 (right); `None` when set.
pub fn VoicePool::set_voice_pan(
  self : VoicePool,
  handle : VoiceHandle,
  pan : Double,
) -> VoiceControlError? {
  self.set_voice_frame(handle, Pan, pan)
}

///|
/// Set this voice's level, at least 0. It scales the voice before pan, so
/// the send follows. `None` when set.
pub fn VoicePool::set_voice_gain(
  self : VoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> VoiceControlError? {
  self.set_voice_frame(handle, Gain, gain)
}

///|
/// Set this voice's gain, from 0 to 1, into the pool's single stereo send
/// output. `None` when set.
pub fn VoicePool::set_voice_send(
  self : VoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> VoiceControlError? {
  self.set_voice_frame(handle, Send, gain)
}

///|
/// Set a staged batch on all selected live voices, in selection order, or
/// change nothing: each voice's graph checks the whole batch first, in
/// selection order, and the first failure is the error, recorded by the pool
/// of the voice that refused (`VoicePool::last_rejection`). Voices may
/// belong to different pools; each takes the batch's slots as its pool's
/// (`VoicePool::slot`). A voice of an earlier template takes each slot's
/// key as its own template binds it. No write moves a gate.
pub fn apply_controls_to_voices(
  voices : Array[(VoicePool, VoiceHandle)],
  batch : ControlBatch[@control.Control],
) -> VoiceControlError? {
  for voice in voices {
    let (pool, handle) = voice
    match pool.sounding_slot(handle) {
      None => return Some(pool.refusal.stale(handle))
      Some(slot) =>
        if slot.addressed.check_all(batch) is Some(_) {
          return Some(pool.refusal.refused_by(slot.addressed))
        }
    }
  }
  for voice in voices {
    if voice.0.sounding_slot(voice.1) is Some(slot) {
      ignore(slot.addressed.set_all(batch))
    }
  }
  None
}

///|
/// Set `key` on an already-sounding voice, or change nothing when its graph
/// rejects the value. `None` when applied. No write moves a gate. Allocates
/// nothing.
pub fn VoicePool::apply_voice_control(
  self : VoicePool,
  handle : VoiceHandle,
  key : @control.Control,
  value : Double,
) -> VoiceControlError? {
  guard self.sounding_slot(handle) is Some(slot) else {
    return Some(self.refusal.stale(handle))
  }
  if slot.playing.controls.set(key, value) is Some(_) {
    return Some(self.refusal.refused_by(slot.playing.controls))
  }
  None
}

///|
/// Set a staged batch, addressed by this pool's slots, on an already-sounding
/// voice, or change nothing when its graph rejects a write. `None` when
/// applied. No write moves a gate. Allocates nothing.
pub fn VoicePool::apply_voice_controls(
  self : VoicePool,
  handle : VoiceHandle,
  batch : ControlBatch[@control.Control],
) -> VoiceControlError? {
  guard self.sounding_slot(handle) is Some(slot) else {
    return Some(self.refusal.stale(handle))
  }
  if slot.addressed.set_all(batch) is Some(_) {
    return Some(self.refusal.refused_by(slot.addressed))
  }
  None
}

///|
/// What the last voice control this pool refused was: the stale handle, the
/// graph's reason (`NoteControls::last_rejection`), or the voice-frame value;
/// `None` before the first refusal. Later successful controls leave it.
/// Allocates, so read it off the audio thread.
pub fn VoicePool::last_rejection(self : VoicePool) -> VoiceRejection? {
  self.refusal.details()
}

///|
/// Each target this pool's template binds `key` to, in binding order;
/// `None` when the template does not bind `key`.
pub fn VoicePool::bindings(
  self : VoicePool,
  key : @control.Control,
) -> ReadOnlyArray[BoundTarget]? {
  self.template.bindings().bindings(key)
}

///|
pub fn VoicePool::voice_state(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceState {
  match self.resolve_slot(handle) {
    None => VoiceState::Idle
    Some(slot) => slot.state
  }
}

///|
pub fn VoicePool::active_voice_count(self : VoicePool) -> Int32 {
  let count = for i in 0..<self.slots.length(); total = 0 {
    if !(self.slots[i].state is VoiceState::Idle) {
      continue total + 1
    }
    continue total
  } nobreak {
    total
  }
  count
}

///|
/// How many voices the pool plays at once: every handle's `slot` is below it.
pub fn VoicePool::max_voices(self : VoicePool) -> Int32 {
  self.slots.length()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call, across both L and R output channels after mixdown.
pub fn VoicePool::last_sanitized_count(self : VoicePool) -> Int32 {
  self.last_sanitized_count
}

///|
pub fn VoicePool::process(
  self : VoicePool,
  context : DspContext,
  left : AudioBuffer,
  right : AudioBuffer,
) -> Unit {
  self.process_outputs(context, left, right, left, right, false)
}

///|
/// Render dry stereo and the pool's single post-pan stereo send in one pass.
pub fn VoicePool::process_with_send(
  self : VoicePool,
  context : DspContext,
  left : AudioBuffer,
  right : AudioBuffer,
  send_left : AudioBuffer,
  send_right : AudioBuffer,
) -> Unit {
  self.process_outputs(context, left, right, send_left, send_right, true)
}

///|
/// Resolve a VoiceHandle to the slot it references, returning None if the
/// handle is out of bounds or stale (slot was stolen and reused).
fn VoicePool::resolve_slot(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceSlot? {
  if handle.slot() < 0 || handle.slot() >= self.slots.length() {
    return None
  }
  let slot = self.slots[handle.slot()]
  if !slot.is_handle_valid(handle) {
    return None
  }
  Some(slot)
}

///|
/// The slot behind `handle` while its voice sounds, release included.
fn VoicePool::sounding_slot(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceSlot? {
  match self.resolve_slot(handle) {
    Some(slot) if !(slot.state is VoiceState::Idle) => Some(slot)
    _ => None
  }
}

///|
/// WHY three-tier priority: Idle slots are free — no audible cost.
/// Releasing voices are already fading out, so stealing them causes minimal
/// pop. Active voices are a last resort — cutting them is audible but
/// unavoidable at full polyphony. Within each tier, oldest-first ensures
/// the most recently played notes survive longest.
fn VoicePool::find_slot(self : VoicePool) -> Int32 {
  let max_voices = self.slots.length()
  // Priority 1: any idle slot (free)
  for i = 0; i < max_voices; i = i + 1 {
    if self.slots[i].state is VoiceState::Idle {
      return i
    }
  }
  // Priority 2: oldest releasing voice (least audible pop)
  let mut best_releasing = -1
  let mut best_releasing_order = @int.MAX_VALUE
  for i = 0; i < max_voices; i = i + 1 {
    if self.slots[i].state is VoiceState::Releasing &&
      self.slots[i].allocation_order < best_releasing_order {
      best_releasing = i
      best_releasing_order = self.slots[i].allocation_order
    }
  }
  if best_releasing >= 0 {
    return best_releasing
  }
  // Priority 3: oldest active voice (audible cut, last resort)
  let mut best_active = 0
  let mut best_active_order = @int.MAX_VALUE
  for i = 0; i < max_voices; i = i + 1 {
    if self.slots[i].allocation_order < best_active_order {
      best_active = i
      best_active_order = self.slots[i].allocation_order
    }
  }
  best_active
}

///|
/// Reassign allocation_order values to a dense sequential range (0, 1, 2, ...)
/// preserving relative ordering. Called when next_allocation_order is about to
/// overflow. This keeps the oldest-first voice-stealing heuristic correct.
fn VoicePool::compact_allocation_orders(self : VoicePool) -> Unit {
  // Collect (slot_index, allocation_order) pairs for non-idle slots
  let pairs = [
    for i in 0..<self.slots.length() if !(self.slots[i].state
    is VoiceState::Idle) => (i, self.slots[i].allocation_order)
  ]
  // Sort by allocation_order ascending to preserve relative age
  pairs.sort_by(fn(a, b) { a.1.compare(b.1) })
  // Reassign sequential orders starting from 0
  for j = 0; j < pairs.length(); j = j + 1 {
    self.slots[pairs[j].0].allocation_order = j
  }
  // Set pool counter to next available value
  self.next_allocation_order = pairs.length()
}

///|
/// Give `slot` the prepared graph, which its note's onset started, with no
/// followers. Nothing carries over from the slot's previous note. Allocates
/// nothing.
fn VoiceSlot::begin(self : VoiceSlot) -> Unit {
  let voicing = self.prepared
  self.playing = voicing
  self.addressed = voicing.controls
  voicing.readers.fill(None)
  voicing.lasts.fill(@control.ControlValue::absent())
}

///|
/// Make the begun `slot` the newest sounding voice, under a new generation.
fn VoicePool::activate(self : VoicePool, slot : VoiceSlot) -> Unit {
  slot.state = VoiceState::Active
  // WHY overflow guard on generation: after 2^31 increments the counter
  // wraps negative, which could revalidate stale VoiceHandles. Resetting
  // to 0 safely invalidates all outstanding handles for this slot.
  slot.generation = if slot.generation >= @int.MAX_VALUE - 1 {
    0
  } else {
    slot.generation + 1
  }
  slot.allocation_order = self.next_allocation_order
  // WHY overflow guard on allocation_order: if the pool-wide counter wraps
  // negative, the oldest-first stealing heuristic breaks. Compact all slot
  // orders into a dense sequential range preserving relative order.
  if self.next_allocation_order >= @int.MAX_VALUE - 1 {
    self.compact_allocation_orders()
  } else {
    self.next_allocation_order = self.next_allocation_order + 1
  }
}

///|
fn VoicePool::process_outputs(
  self : VoicePool,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  send_left : AudioBuffer,
  send_right : AudioBuffer,
  write_send : Bool,
) -> Unit {
  let mut sample_count = context.block_size()
  if left_output.length() < sample_count {
    sample_count = left_output.length()
  }
  if right_output.length() < sample_count {
    sample_count = right_output.length()
  }
  if write_send {
    if send_left.length() < sample_count {
      sample_count = send_left.length()
    }
    if send_right.length() < sample_count {
      sample_count = send_right.length()
    }
  }
  for slot in self.slots {
    if slot.state is VoiceState::Idle {
      continue
    }
    let graph = slot.playing.graph
    graph.process(context, slot.mono_buffer)
    let frame = slot.playing.controls.frame()
    let left_gain = frame.left_gain()
    let right_gain = frame.right_gain()
    if write_send {
      let send_gain = frame.send()
      for s = 0; s < sample_count; s = s + 1 {
        let mono = slot.mono_buffer.get(s)
        let left = mono * left_gain
        let right = mono * right_gain
        left_output.set(s, left_output.get(s) + left)
        right_output.set(s, right_output.get(s) + right)
        send_left.set(s, send_left.get(s) + left * send_gain)
        send_right.set(s, send_right.get(s) + right * send_gain)
      }
    } else {
      for s = 0; s < sample_count; s = s + 1 {
        let mono = slot.mono_buffer.get(s)
        left_output.set(s, left_output.get(s) + mono * left_gain)
        right_output.set(s, right_output.get(s) + mono * right_gain)
      }
    }
    // Reclaim voices whose envelope has finished, whether in Release
    // or Active (e.g. sustain=0 decay completed). Without this check,
    // silent voices accumulate as zombies and force audible steals.
    if graph.is_voice_finished() {
      slot.state = VoiceState::Idle
    }
  }
  self.last_sanitized_count = @dsp.sanitize_buffer(left_output, sample_count) +
    @dsp.sanitize_buffer(right_output, sample_count)
  if write_send {
    ignore(@dsp.sanitize_buffer(send_left, sample_count))
    ignore(@dsp.sanitize_buffer(send_right, sample_count))
  }
}

///|
/// Gate timing selected by the instrument. Release continues after gate-off.
#derive(Debug, Eq)
pub(all) enum NoteGate {
  /// The gate lasts the event.
  EventEnd
  /// The gate lasts the seconds `note_gate` wrote.
  AfterSeconds
}

///|
pub extend NoteGate with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NoteGate with Eq::{not_equal, equal}

///|
/// Where `note_gate` writes a held note's gate length: `attack + hold`, both
/// in their control's domain, so at most `2 × MAX_SECONDS`. Only `note_gate`
/// writes one; a new one holds 0. Make it off the audio thread and reuse it.
pub struct GateSeconds {
  priv mut seconds : Double
}

///|
pub fn GateSeconds::GateSeconds() -> GateSeconds {
  { seconds: 0.0, }
}

///|
pub fn GateSeconds::seconds(self : GateSeconds) -> Double {
  self.seconds
}

///|
/// Resolve gate timing without starting a voice or changing the input controls.
/// Controls are in score units: attack and hold in seconds. Instruments
/// without all four envelope bindings retain their event gate. A held note's
/// gate lasts its attack and hold, written to `seconds`. `None` when a held
/// note's attack or hold lies outside its control's domain: the note is
/// rejected. Allocates nothing.
pub fn[C : @control.ControlSource] VoicePool::note_gate(
  self : VoicePool,
  controls : C,
  seconds : GateSeconds,
) -> NoteGate? {
  guard self.envelope is Full(default_attack) &&
    !controls.value(Hold).is_absent() else {
    return Some(EventEnd)
  }
  let attack = controls.value(Attack).unwrap_or(default_attack)
  let hold = controls.value(Hold).unwrap_or(0.0)
  guard @control.Control::Attack.admits(attack) &&
    @control.Control::Hold.admits(hold) else {
    return None
  }
  seconds.seconds = attack + hold
  Some(AfterSeconds)
}

///|
fn[C : @control.ControlSource] VoicePool::holds(
  self : VoicePool,
  controls : C,
) -> Bool {
  self.envelope is Full(_) && !controls.value(Hold).is_absent()
}
