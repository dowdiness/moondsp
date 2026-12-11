///|
using @dsp {type DspContext, type StereoView}

///|
using @graph {
  type BoundTarget,
  type Patch,
  type ValueRef,
  type ControlUpdate,
  type BindingMap,
  type ParamHandle,
  type GateHandle,
  type PatchRuntime,
  type PatchCompileError,
  type PatchRejection,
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
  /// No note would open or close this envelope.
  UngatedEnvelope(Int32)
  /// Closing a note's gates would set this target.
  GateKeyNotGate(BoundTarget)
  /// The template's cell of this name lets its voice parameter leave the
  /// parameter's domain.
  InvalidVoiceValueRange(String)
  /// The template's graph does not compile into a voice.
  CompileRejected(PatchCompileError)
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
/// Flat, zero-allocation outcome of a voice pool control operation.
/// When not `Applied`, the pool's `last_rejection` names the handle, key,
/// target, and value off the audio thread.
#derive(Debug, Eq)
pub(all) enum VoiceStatus {
  /// The voice operation succeeded.
  Applied
  /// The handle's voice was stolen, or no longer sounds.
  InvalidVoiceHandle
  /// The voice's patch refused a control.
  PatchRejected
  /// The note would have no gate length.
  InvalidHeldValue
}

///|
pub fn VoiceStatus::is_applied(self : VoiceStatus) -> Bool {
  self is Applied
}

///|
pub extend VoiceStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceStatus with Eq::{not_equal, equal}

///|
pub impl Show for VoiceStatus with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceStatus with Show::{to_string, output}

///|
/// What a pool's last refused voice control was: its `last_rejection`, one
/// case for each refused `VoiceStatus`.
#derive(Debug, Eq)
pub(all) enum VoiceRejection {
  InvalidVoiceHandle(VoiceHandle)
  Patch(PatchRejection[@control.Control])
  InvalidHeldValue(@control.Control, Double)
  MissingHeldAttack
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
/// Which voice control a pool refused last.
priv enum Refused {
  /// A handle that names no sounding voice.
  Stale
  /// A held note's value outside its domain.
  Held
  MissingAttack
  /// A control the voice's graph refused, recording why.
  ByGraph
  /// A write of `Gate` by key.
  GateKey
  /// A staged write of the template's `Gate` slot.
  GateEntry
}

///|
/// Where a pool records its last refused voice control. It is made with the
/// pool, and a refusal overwrites it in place, allocating nothing: the graph
/// it keeps is a reference to an existing one.
priv struct Refusal {
  mut refused : Refused?
  mut handle : VoiceHandle
  /// For a control a voice's graph refused, that graph, which records why
  /// (`Dsp::last_rejection`).
  mut graph : PatchRuntime[@control.Control]
  /// For `GateEntry`, the index in its batch of the write to `Gate`.
  mut entry : Int32
  /// The refused key and value, for `Held`.
  mut key : @control.Control
  mut value : Double
}

///|
fn Refusal::Refusal(graph : PatchRuntime[@control.Control]) -> Refusal {
  {
    refused: None,
    handle: VoiceHandle(0L),
    graph,
    entry: 0,
    key: Attack,
    value: 0.0,
  }
}

///|
/// Record that `handle` names no sounding voice.
fn Refusal::stale(self : Refusal, handle : VoiceHandle) -> VoiceStatus {
  self.handle = handle
  self.refused = Some(Stale)
  InvalidVoiceHandle
}

///|
/// Record that a held note's `key` is `value`, outside its domain.
fn Refusal::held(
  self : Refusal,
  key : @control.Control,
  value : Double,
) -> VoiceStatus {
  self.key = key
  self.value = value
  self.refused = Some(Held)
  InvalidHeldValue
}

///|
/// Record that `graph` refused a control, and recorded why.
fn Refusal::refused_by(
  self : Refusal,
  graph : PatchRuntime[@control.Control],
) -> VoiceStatus {
  self.graph = graph
  self.refused = Some(ByGraph)
  PatchRejected
}

///|
/// Record that a voice control wrote `Gate` by key.
fn Refusal::gate_write(self : Refusal) -> VoiceStatus {
  self.refused = Some(GateKey)
  PatchRejected
}

///|
/// Record that the `entry`-th write of a staged batch wrote `Gate`.
fn Refusal::gate_entry(self : Refusal, entry : Int32) -> VoiceStatus {
  self.entry = entry
  self.refused = Some(GateEntry)
  PatchRejected
}

///|
/// The last recorded refusal, or `None` before the first. Allocates.
fn Refusal::details(self : Refusal) -> VoiceRejection? {
  guard self.refused is Some(refused) else { return None }
  let details : VoiceRejection = match refused {
    Stale => InvalidVoiceHandle(self.handle)
    Held => InvalidHeldValue(self.key, self.value)
    MissingAttack => MissingHeldAttack
    ByGraph => Patch(self.graph.last_rejection().unwrap())
    GateKey => Patch(UnknownKey(@control.Control::Gate, entry=None))
    GateEntry =>
      Patch(UnknownKey(@control.Control::Gate, entry=Some(self.entry)))
  }
  Some(details)
}

///|
/// A parameter every voice may have outside its graph (ADR-0019 Decision 8),
/// kept in a cell of its graph.
#derive(Debug, Eq)
pub(all) enum VoiceParam {
  Gain
  Pan
  ReverbSend
  DelaySend
  Duck
}

///|
pub extend VoiceParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceParam with Eq::{not_equal, equal}

///|
/// The name of the parameter's cell.
fn VoiceParam::cell_name(self : VoiceParam) -> String {
  match self {
    Gain => "voice.gain"
    Pan => "voice.pan"
    ReverbSend => "voice.send"
    DelaySend => "voice.delay"
    Duck => "voice.duck"
  }
}

///|
const MAX_FINITE_FLOAT_INPUT : Double = 0x1.fffffefffffffp127

///|
/// Single source of truth for each voice-frame parameter's `(name, min, max, default)`.
fn VoiceParam::spec(self : VoiceParam) -> (String, Double, Double, Double) {
  let name = self.cell_name()
  match self {
    Gain => (name, 0.0, MAX_FINITE_FLOAT_INPUT, 1.0)
    Pan => (name, -1.0, 1.0, 0.0)
    ReverbSend => (name, 0.0, 1.0, 0.0)
    DelaySend => (name, 0.0, 1.0, 0.0)
    Duck => (name, 0.0, 1.0, 0.0)
  }
}

///|
/// Register this voice-frame parameter's value cell on `patch` under `key`.
pub fn[K] VoiceParam::bind_to(
  self : VoiceParam,
  patch : @graph.PatchBuilder[K],
  key : K,
) -> Unit {
  let (name, min, max, default) = self.spec()
  patch.value(key~, name~, min~, max~, default~)
}

///|
/// How a voice mixes its graph's output: the cells of its parameters, each
/// `None` when its template does not bind it, and the equal-power gains of
/// the pan it last read.
priv struct VoiceFrame {
  gain : ValueRef?
  pan : ValueRef?
  send : ValueRef?
  delay_send : ValueRef?
  duck : ValueRef?
  /// WHY the gain pair cached: a voice mixes every block, and a pan changes
  /// at control rate, so the trig runs once per change.
  mut panned : Double
  mut pan_left_gain : Float
  mut pan_right_gain : Float
}

///|
/// The frame of a graph compiled from `template`, at centre pan.
fn VoiceFrame::of(patch : Patch[@control.Control]) -> VoiceFrame {
  {
    gain: patch.value(VoiceParam::Gain.cell_name()),
    pan: patch.value(VoiceParam::Pan.cell_name()),
    send: patch.value(VoiceParam::ReverbSend.cell_name()),
    delay_send: patch.value(VoiceParam::DelaySend.cell_name()),
    duck: patch.value(VoiceParam::Duck.cell_name()),
    panned: 0.0,
    pan_left_gain: @dsp.pan_left_gain(@dsp.PanPosition::from_valid(0.0)),
    pan_right_gain: @dsp.pan_right_gain(@dsp.PanPosition::from_valid(0.0)),
  }
}

///|
/// Read `graph`'s pan, recomputing its gains when it moved. Allocates
/// nothing.
fn VoiceFrame::follow_pan(
  self : VoiceFrame,
  graph : PatchRuntime[@control.Control],
) -> Unit {
  guard self.pan is Some(cell) else { return }
  let pan = graph.value(cell)
  if pan != self.panned {
    self.panned = pan
    let position = @dsp.PanPosition::from_valid(pan)
    self.pan_left_gain = @dsp.pan_left_gain(position)
    self.pan_right_gain = @dsp.pan_right_gain(position)
  }
}

///|
/// `graph`'s gain. Allocates nothing.
fn VoiceFrame::gain(
  self : VoiceFrame,
  graph : PatchRuntime[@control.Control],
) -> Double {
  match self.gain {
    Some(cell) => graph.value(cell)
    None => 1.0
  }
}

///|
/// `graph`'s post-pan gain into its pool's send. Allocates nothing.
fn VoiceFrame::send(
  self : VoiceFrame,
  graph : PatchRuntime[@control.Control],
) -> Double {
  match self.send {
    Some(cell) => graph.value(cell)
    None => 0.0
  }
}

///|
/// `graph`'s post-pan gain into its pool's delay send. Allocates nothing.
fn VoiceFrame::delay_send(
  self : VoiceFrame,
  graph : PatchRuntime[@control.Control],
) -> Double {
  match self.delay_send {
    Some(cell) => graph.value(cell)
    None => 0.0
  }
}

///|
/// `graph`'s sidechain ducking depth in `[0.0, 1.0]`. Allocates nothing.
fn VoiceFrame::duck(
  self : VoiceFrame,
  graph : PatchRuntime[@control.Control],
) -> Double {
  match self.duck {
    Some(cell) => graph.value(cell)
    None => 0.0
  }
}

///|
/// A graph prepared for one template, and what the voice playing it follows.
priv struct Voicing {
  patch : Patch[@control.Control]
  /// The graph, keyed writes addressed by the slots of `template`.
  graph : PatchRuntime[@control.Control]
  /// `graph` for the values of followed buses, whose refusals are not the
  /// pool's.
  follows : PatchRuntime[@control.Control]
  /// The slot of each key of `template`, in key order.
  slots : FixedArray[ParamHandle[@control.Control]?]
  /// The slot of `Gate`, or `None` when the graph has no envelope to gate.
  gate : GateHandle[@control.Control]?
  frame : VoiceFrame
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
  patch : Patch[@control.Control],
  slots : FixedArray[ParamHandle[@control.Control]?],
  gate : GateHandle[@control.Control]?,
  context : DspContext,
) -> Voicing raise VoicePoolError {
  let graph = PatchRuntime(patch, context, channels=Mono) catch {
    error => raise CompileRejected(error)
  }
  {
    patch,
    graph,
    follows: graph.rebind(patch),
    slots,
    gate,
    frame: VoiceFrame::of(patch),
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
  Full(Double?)
}

///|
fn Envelope::of(bindings : BindingMap[@control.Control]) -> Envelope {
  if bindings.bindings(Attack) is Some(_) &&
    bindings.bindings(Decay) is Some(_) &&
    bindings.bindings(Sustain) is Some(_) &&
    bindings.bindings(Release) is Some(_) {
    Full(bindings.default_value(Attack))
  } else {
    Partial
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
  /// `playing.graph` addressed by the slots of the pool's template, which a
  /// staged batch names.
  mut addressed : PatchRuntime[@control.Control]
  mut state : VoiceState
  mut generation : Int32
  mut allocation_order : Int32
}

///|
fn VoiceSlot::VoiceSlot(index : Int32, voicing : Voicing) -> VoiceSlot {
  {
    index,
    playing: voicing,
    prepared: voicing,
    addressed: voicing.graph,
    state: VoiceState::Idle,
    generation: 0,
    allocation_order: 0,
  }
}

///|
fn VoiceSlot::is_handle_valid(self : VoiceSlot, handle : VoiceHandle) -> Bool {
  handle.generation() == self.generation
}

///|
/// A polyphonic pool of voices playing one bound template.
pub struct VoicePool {
  priv slots : FixedArray[VoiceSlot]
  priv mut patch : Patch[@control.Control]
  /// The slot of `Gate` in `template`, which no staged batch may write.
  priv mut gate : GateHandle[@control.Control]?
  priv mut envelope : Envelope
  /// A note's onset values, staged by the slots of `template`.
  priv mut onset : ControlUpdate[@control.Control]
  /// Whether the onset `check_note_on` staged is a held note's.
  priv mut onset_held : Bool
  /// The staged held note's gate length in seconds (attack plus hold).
  priv mut onset_seconds : Double
  priv context : DspContext
  priv mut next_allocation_order : Int32
  priv mut last_sanitized_count : Int32
  /// Why the last voice control it refused was refused.
  priv refusal : Refusal
}

///|
/// Graphs for `count` voices of `template`.
fn prepare_voicings(
  patch : Patch[@control.Control],
  context : DspContext,
  count : Int32,
) -> Array[Voicing] raise VoicePoolError {
  let gates = patch.bindings().bindings(@control.Control::Gate)
  if gates is Some(targets) {
    for target in targets {
      guard target is Gate(_) else { raise GateKeyNotGate(target) }
    }
  }
  for node in patch.adsr_nodes() {
    guard gates is Some(targets) &&
      targets.iter().any(target => target is Gate(gate) && gate.node() == node) else {
      raise UngatedEnvelope(node)
    }
  }
  for binding in patch.bindings().in_order() {
    guard binding.1 is Value(_, name~, min~, max~) else { continue }
    let valid = if name == VoiceParam::Pan.cell_name() {
      @dsp.is_pan_position(min) && @dsp.is_pan_position(max)
    } else if name == VoiceParam::Duck.cell_name() {
      min >= 0.0 && max <= 1.0
    } else if name == VoiceParam::Gain.cell_name() ||
      name == VoiceParam::ReverbSend.cell_name() ||
      name == VoiceParam::DelaySend.cell_name() {
      min >= -MAX_FINITE_FLOAT_INPUT && max <= MAX_FINITE_FLOAT_INPUT
    } else {
      true
    }
    guard valid else { raise InvalidVoiceValueRange(name) }
  }
  let keys = patch.bindings().keys()
  let slots = FixedArray::makei(keys.length(), index => {
    patch.control(keys[index])
  })
  let gate = patch.gate_control(@control.Control::Gate)
  let voicings = []
  for _ in 0..<count {
    voicings.push(Voicing(patch, slots, gate, context))
  }
  voicings
}

///|
/// A batch taking one write for each key `patch` binds.
fn onset_batch(
  patch : Patch[@control.Control],
) -> ControlUpdate[@control.Control] {
  ControlUpdate(capacity=patch.bindings().keys().length()) catch {
    NegativeCapacity(_) => abort("a key count is not negative")
  }
}

///|
/// A pool of `max_voices` voices of `patch`, each with its graph
/// compiled, so starting a note never compiles.
pub fn VoicePool::VoicePool(
  patch : Patch[@control.Control],
  context : DspContext,
  max_voices~ : Int32 = 32,
) -> VoicePool raise VoicePoolError {
  if max_voices <= 0 {
    raise VoicePoolError::InvalidMaxVoices
  }
  let voicings = prepare_voicings(patch, context, max_voices)
  {
    slots: FixedArray::makei(max_voices, i => VoiceSlot(i, voicings[i])),
    patch,
    gate: patch.gate_control(@control.Control::Gate),
    envelope: Envelope::of(patch.bindings()),
    onset: onset_batch(patch),
    onset_held: false,
    onset_seconds: 0.0,
    context,
    next_allocation_order: 0,
    last_sanitized_count: 0,
    refusal: Refusal(voicings[0].graph),
  }
}

///|
/// Play `patch` from the next note on, with every voice's graph compiled
/// now; sounding voices finish on the patch they play. Raises as the
/// constructor does, changing nothing.
pub fn VoicePool::set_patch(
  self : VoicePool,
  patch : Patch[@control.Control],
) -> Unit raise VoicePoolError {
  let voicings = prepare_voicings(patch, self.context, self.slots.length())
  for index, slot in self.slots {
    slot.prepared = voicings[index]
    if slot.state is VoiceState::Idle {
      slot.playing = voicings[index]
      slot.addressed = voicings[index].graph
    } else {
      slot.addressed = slot.playing.graph.rebind(patch)
    }
  }
  self.patch = patch
  self.gate = patch.gate_control(@control.Control::Gate)
  self.envelope = Envelope::of(patch.bindings())
  self.onset = onset_batch(patch)
}

///|
/// The slot of `key` in this pool's template, or `None` when it does not bind
/// `key`. A staged batch for this pool's voices names these slots;
/// `set_template` gives the pool new ones.
pub fn VoicePool::control(
  self : VoicePool,
  key : @control.Control,
) -> ParamHandle[@control.Control]? {
  guard !(key is Gate) else { return None }
  self.patch.control(key)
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
/// the slots of the template it plays.
fn VoicePool::followed(
  self : VoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> Int32? {
  guard self.sounding_slot(handle) is Some(slot) else { return None }
  let readers = slot.playing.readers
  let mut seen = 0
  for followed in 0..<readers.length() {
    if readers[followed] is Some(_) {
      if seen == index {
        return Some(followed)
      }
      seen += 1
    }
  }
  None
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
  guard self.followed(handle, index) is Some(followed) else { return None }
  Some(self.slots[handle.slot()].playing.patch.bindings().keys()[followed])
}

///|
/// The reader of the `index`-th bus the voice behind `handle` follows, as
/// `followed_key` orders them.
pub fn VoicePool::followed_reader(
  self : VoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> ((Int64, Int64) -> @control.ControlValue)? {
  guard self.followed(handle, index) is Some(followed) else { return None }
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
/// What `note_on(controls, _)` would refuse, claiming no voice and changing
/// none: a held note's attack or hold outside its domain, then an onset
/// value the template's graph refuses. A refusal is recorded for
/// `last_rejection`. Stages the onset `note_on` restarts a voice from.
/// Allocates nothing when `controls` reads without allocating.
pub fn[C : @control.ControlSource] VoicePool::check_note_on(
  self : VoicePool,
  controls : C,
) -> VoiceStatus {
  let mut held = false
  let mut seconds = 0.0
  if self.envelope is Full(default_attack) && !controls.value(Hold).is_absent() {
    let given = controls.value(Attack)
    let attack = if !given.is_absent() {
      given.unwrap_or(0.0)
    } else if default_attack is Some(value) {
      value
    } else {
      self.refusal.refused = Some(MissingAttack)
      return InvalidHeldValue
    }
    let hold = controls.value(Hold).unwrap_or(0.0)
    guard @control.Control::Attack.admits(attack) else {
      return self.refusal.held(Attack, attack)
    }
    guard @control.Control::Hold.admits(hold) else {
      return self.refusal.held(Hold, hold)
    }
    held = true
    seconds = attack + hold
  }
  self.onset_held = held
  self.onset_seconds = seconds
  // Every prepared voicing compiles the pool's template and shares its
  // slots, so one checks the onset for all.
  let voicing = self.slots[0].prepared
  let keys = voicing.patch.bindings().keys()
  let onset = self.onset
  onset.clear()
  for index in 0..<keys.length() {
    let key = keys[index]
    guard !(key is Gate) else { continue }
    let value = onset_value(controls, key, held)
    if !value.is_absent() {
      if voicing.slots[index] is Some(handle) {
        ignore(onset.set(handle, value.unwrap_or(0.0)))
      }
    }
  }
  if voicing.gate is Some(gate) {
    ignore(onset.gate_on(gate))
  }
  if !(voicing.graph.check(onset) is Applied) {
    return self.refusal.refused_by(voicing.graph)
  }
  Applied
}

///|
/// Start a voice from a note's controls, refused as `check_note_on`
/// refuses.
///
/// A held note's decay is 0 and its sustain 1. Each bound key's onset value
/// is staged in key order, the order of the keys' first bindings, and
/// `Gate` = 1 last; keys this pool does not bind are ignored, and no onset
/// value writes `Gate`. The voice's graph restarts from them
/// (`Dsp::restart`).
///
/// Each key whose value varies keeps following it while the voice sounds,
/// unless the key is fixed at onset (`Control::follows`); `update_follows`
/// applies it. Allocates nothing when `controls` reads without allocating.
pub fn[C : @control.ControlSource] VoicePool::note_on(
  self : VoicePool,
  controls : C,
) -> NoteOnResult {
  match self.check_note_on(controls) {
    Applied => ()
    InvalidHeldValue => return NoteOnResult::rejected(InvalidHeldValue)
    PatchRejected | InvalidVoiceHandle =>
      return NoteOnResult::rejected(PatchRejected)
  }
  let held = self.onset_held
  let seconds = self.onset_seconds
  let slot = self.slots[self.find_slot()]
  let voicing = slot.prepared
  let keys = voicing.patch.bindings().keys()
  if !(voicing.graph.restart(self.onset) is Applied) {
    ignore(self.refusal.refused_by(voicing.graph))
    return NoteOnResult::rejected(PatchRejected)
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
  {
    status: Started,
    handle: VoiceHandle::from_parts(slot=slot.index, generation=slot.generation),
    gate: if held {
      AfterSeconds
    } else {
      EventEnd
    },
    seconds,
  }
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
      ignore(
        match voicing.slots[index] {
          Some(handle) =>
            voicing.follows.set_handle(handle, value.unwrap_or(0.0))
          None => Applied
        },
      )
    }
  }
}

///|
/// Release the voice behind `handle`.
pub fn VoicePool::note_off(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  slot.playing.close_gates()
  slot.state = VoiceState::Releasing
  Applied
}

///|
/// Write `Gate` = 0.
fn Voicing::close_gates(self : Voicing) -> Unit {
  if self.gate is Some(gate) {
    ignore(self.graph.set_gate_handle(gate, false))
  }
}

///|
/// Silence the voice behind `handle` at once; returns `Applied` when it stops,
/// otherwise why not. Allocates nothing.
pub fn VoicePool::silence_voice(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  slot.playing.graph.reset()
  slot.state = VoiceState::Idle
  Applied
}

///|
pub fn VoicePool::note_off_all(self : VoicePool) -> Unit {
  for slot in self.slots {
    if slot.state is VoiceState::Active {
      slot.playing.close_gates()
      slot.state = VoiceState::Releasing
    }
  }
}

///|
pub fn VoicePool::silence_all(self : VoicePool) -> Unit {
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.playing.graph.reset()
      slot.state = VoiceState::Idle
    }
  }
}

///|
/// Sounding voices of one pool chosen to take one staged batch together. It
/// has room for every voice of its pool, so filling it allocates nothing;
/// make it off the audio thread and reuse it.
pub struct VoiceSelection {
  priv pool : VoicePool
  /// By slot: whether its voice is chosen, and the handle naming it.
  priv chosen : FixedArray[Bool]
  priv handles : FixedArray[VoiceHandle]
  priv mut count : Int32
}

///|
/// An empty selection of `pool`'s voices.
pub fn VoiceSelection::VoiceSelection(pool : VoicePool) -> VoiceSelection {
  let voices = pool.slots.length()
  {
    pool,
    chosen: FixedArray::make(voices, false),
    handles: FixedArray::make(voices, VoiceHandle(0L)),
    count: 0,
  }
}

///|
/// Choose no voice. Allocates nothing.
pub fn VoiceSelection::clear(self : VoiceSelection) -> Unit {
  self.chosen.fill(false)
  self.count = 0
}

///|
/// Choose the voice behind `handle`; `None` when it sounds, otherwise why
/// not, recorded by the pool (`VoicePool::last_rejection`). A voice chosen
/// twice is chosen once. Allocates nothing.
pub fn VoiceSelection::push(
  self : VoiceSelection,
  handle : VoiceHandle,
) -> VoiceStatus {
  guard self.pool.sounding_slot(handle) is Some(slot) else {
    return self.pool.refusal.stale(handle)
  }
  if !self.chosen[slot.index] {
    self.chosen[slot.index] = true
    self.count += 1
  }
  self.handles[slot.index] = handle
  Applied
}

///|
/// How many voices are chosen.
pub fn VoiceSelection::length(self : VoiceSelection) -> Int32 {
  self.count
}

///|
/// Set a staged batch, addressed by the pool's slots (`VoicePool::slot`), on
/// every chosen voice, or change nothing. Refused, in this order, when a
/// chosen voice no longer sounds, when the batch writes `Gate`, or when a
/// voice's graph refuses it, voices checked in slot order; the first refusal
/// is the error, recorded by the pool (`VoicePool::last_rejection`). A voice
/// of an earlier template takes each slot's key as its own template binds
/// it. Allocates nothing.
pub fn VoiceSelection::apply(
  self : VoiceSelection,
  batch : ControlUpdate[@control.Control],
) -> VoiceStatus {
  let pool = self.pool
  for index, chosen in self.chosen {
    if chosen && pool.sounding_slot(self.handles[index]) is None {
      return pool.refusal.stale(self.handles[index])
    }
  }
  let gate_check = pool.refuse_gate(batch)
  guard gate_check is Applied else { return gate_check }
  for index, chosen in self.chosen {
    if chosen && !(pool.slots[index].addressed.check(batch) is Applied) {
      return pool.refusal.refused_by(pool.slots[index].addressed)
    }
  }
  for index, chosen in self.chosen {
    if chosen {
      ignore(pool.slots[index].addressed.apply(batch))
    }
  }
  Applied
}

///|
/// Refuse `batch` when it writes this pool's `Gate` slot, recording the
/// first such write.
fn VoicePool::refuse_gate(
  self : VoicePool,
  batch : ControlUpdate[@control.Control],
) -> VoiceStatus {
  guard self.gate is Some(gate) else { return Applied }
  for entry in 0..<batch.length() {
    if batch.matches_gate(entry, gate) {
      return self.refusal.gate_entry(entry)
    }
  }
  Applied
}

///|
/// Set `key` on an already-sounding voice, or change nothing when its graph
/// rejects the value. Allocates nothing.
pub fn VoicePool::set(
  self : VoicePool,
  handle : VoiceHandle,
  key : @control.Control,
  value : Double,
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  guard !(key is Gate) else { return self.refusal.gate_write() }
  if !(slot.playing.graph.set(key, value) is Applied) {
    return self.refusal.refused_by(slot.playing.graph)
  }
  Applied
}

///|
/// Set a staged batch, addressed by this pool's slots, on an already-sounding
/// voice, or change nothing: refused when the handle names no sounding voice,
/// when the batch writes `Gate`, or when the voice's graph refuses a write.
/// `None` when applied. Allocates nothing.
pub fn VoicePool::apply(
  self : VoicePool,
  handle : VoiceHandle,
  batch : ControlUpdate[@control.Control],
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  let gate_check = self.refuse_gate(batch)
  guard gate_check is Applied else { return gate_check }
  if !(slot.addressed.apply(batch) is Applied) {
    return self.refusal.refused_by(slot.addressed)
  }
  Applied
}

///|
/// What the last voice control this pool refused was: the stale handle, the
/// graph's reason (`Dsp::last_rejection`), or the held note's value; `None`
/// before the first refusal. Later successful controls leave it.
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
  self.patch.bindings().bindings(key)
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
/// process() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn VoicePool::last_sanitized_count(self : VoicePool) -> Int32 {
  self.last_sanitized_count
}

///|
/// Clamp `value` into `[0.0, 1.0]`, mapping NaN to `0.0`.
fn clamp_unit_float(value : Float) -> Float {
  let zero : Float = 0.0
  let one : Float = 1.0
  if value <= zero || value != value {
    zero
  } else if value >= one {
    one
  } else {
    value
  }
}

///|
/// Gain multiplier for one sample under sidechain ducking (`depth` in `[0.0, 1.0]`).
/// Clamps the envelope sample to `[0.0, 1.0]` so ducking only attenuates.
fn sample_duck_gain(
  envelope : @dsp.AudioBuffer,
  sample_index : Int32,
  depth : Float,
) -> Float {
  (1.0 : Float) - depth * clamp_unit_float(envelope.get(sample_index))
}

///|
/// Accumulate a mono voice buffer into the dry stereo output bus.
fn accumulate_dry_stereo_bus(
  mono_buffer : ArrayView[Float],
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
) -> Unit {
  let bus_left = bus.left()
  let bus_right = bus.right()
  for sample_index in 0..<sample_count {
    let mono = mono_buffer[sample_index]
    bus_left[sample_index] = bus_left[sample_index] + mono * left_gain
    bus_right[sample_index] = bus_right[sample_index] + mono * right_gain
  }
}

///|
/// Accumulate a sidechain-ducked mono voice buffer into the dry stereo bus.
fn accumulate_ducked_dry_stereo_bus(
  mono_buffer : ArrayView[Float],
  duck_envelope : @dsp.AudioBuffer,
  duck_depth : Float,
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
) -> Unit {
  let bus_left = bus.left()
  let bus_right = bus.right()
  for sample_index in 0..<sample_count {
    let mono = mono_buffer[sample_index] *
      sample_duck_gain(duck_envelope, sample_index, duck_depth)
    bus_left[sample_index] = bus_left[sample_index] + mono * left_gain
    bus_right[sample_index] = bus_right[sample_index] + mono * right_gain
  }
}

///|
/// Accumulate a post-pan send (`(mono * pan_gain) * send_gain`) into `bus`.
fn accumulate_send_stereo_bus(
  mono_buffer : ArrayView[Float],
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
  send_gain : Float,
) -> Unit {
  let bus_left = bus.left()
  let bus_right = bus.right()
  for sample_index in 0..<sample_count {
    let mono = mono_buffer[sample_index]
    let left = mono * left_gain
    let right = mono * right_gain
    bus_left[sample_index] = bus_left[sample_index] + left * send_gain
    bus_right[sample_index] = bus_right[sample_index] + right * send_gain
  }
}

///|
/// Accumulate a sidechain-ducked post-pan send into `bus`.
fn accumulate_ducked_send_stereo_bus(
  mono_buffer : ArrayView[Float],
  duck_envelope : @dsp.AudioBuffer,
  duck_depth : Float,
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
  send_gain : Float,
) -> Unit {
  let bus_left = bus.left()
  let bus_right = bus.right()
  for sample_index in 0..<sample_count {
    let mono = mono_buffer[sample_index] *
      sample_duck_gain(duck_envelope, sample_index, duck_depth)
    let left = mono * left_gain
    let right = mono * right_gain
    bus_left[sample_index] = bus_left[sample_index] + left * send_gain
    bus_right[sample_index] = bus_right[sample_index] + right * send_gain
  }
}

///|
/// Mix one voice into the dry output bus, hoisting ducking out of the loop.
fn mix_voice_into_dry_bus(
  mono_buffer : ArrayView[Float],
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
  duck_envelope : @dsp.AudioBuffer?,
  duck_depth : Float,
) -> Unit {
  match duck_envelope {
    Some(envelope) =>
      accumulate_ducked_dry_stereo_bus(
        mono_buffer, envelope, duck_depth, sample_count, bus, left_gain, right_gain,
      )
    None =>
      accumulate_dry_stereo_bus(
        mono_buffer, sample_count, bus, left_gain, right_gain,
      )
  }
}

///|
/// Mix one voice into a post-pan send bus, hoisting ducking out of the loop.
fn mix_voice_into_send_bus(
  mono_buffer : ArrayView[Float],
  sample_count : Int32,
  bus : StereoView,
  left_gain : Float,
  right_gain : Float,
  send_gain : Float,
  duck_envelope : @dsp.AudioBuffer?,
  duck_depth : Float,
) -> Unit {
  match duck_envelope {
    Some(envelope) =>
      accumulate_ducked_send_stereo_bus(
        mono_buffer, envelope, duck_depth, sample_count, bus, left_gain, right_gain,
        send_gain,
      )
    None =>
      accumulate_send_stereo_bus(
        mono_buffer, sample_count, bus, left_gain, right_gain, send_gain,
      )
  }
}

///|
/// Render active voices into `output`, optionally accumulating post-pan
/// stereo `reverb_send` and `delay_send` buses in the same pass and applying
/// per-sample sidechain ducking from `duck_envelope`.
pub fn VoicePool::process(
  self : VoicePool,
  output~ : StereoView,
  reverb_send~ : StereoView = StereoView::empty(),
  delay_send~ : StereoView = StereoView::empty(),
  duck_envelope? : @dsp.AudioBuffer,
) -> Unit {
  let block_size = output.length()
  if block_size <= 0 || block_size > self.context.block_size() {
    self.last_sanitized_count = 0
    return
  }
  let has_reverb = reverb_send.length() > 0
  let has_delay = delay_send.length() > 0
  let mut sample_count = block_size
  if has_reverb && reverb_send.length() < sample_count {
    sample_count = reverb_send.length()
  }
  if has_delay && delay_send.length() < sample_count {
    sample_count = delay_send.length()
  }
  if duck_envelope is Some(envelope) && envelope.length() < sample_count {
    sample_count = envelope.length()
  }
  if sample_count <= 0 {
    self.last_sanitized_count = 0
    return
  }
  let mut sanitized = 0
  for slot in self.slots {
    if slot.state is VoiceState::Idle {
      continue
    }
    let graph = slot.playing.graph
    ignore(graph.process_frames(sample_count))
    sanitized += graph.last_sanitized_count()
    let mono_buffer = graph.left()
    let slot_samples = if mono_buffer.length() < sample_count {
      mono_buffer.length()
    } else {
      sample_count
    }
    let frame = slot.playing.frame
    frame.follow_pan(graph)
    let gain = Float::from_double(frame.gain(graph))
    let left_gain = gain * frame.pan_left_gain
    let right_gain = gain * frame.pan_right_gain
    let duck_depth = Float::from_double(frame.duck(graph))
    let active_duck = match duck_envelope {
      Some(envelope) if duck_depth > (0.0 : Float) => Some(envelope)
      _ => None
    }
    mix_voice_into_dry_bus(
      mono_buffer, slot_samples, output, left_gain, right_gain, active_duck, duck_depth,
    )
    if has_reverb {
      mix_voice_into_send_bus(
        mono_buffer,
        slot_samples,
        reverb_send,
        left_gain,
        right_gain,
        Float::from_double(frame.send(graph)),
        active_duck,
        duck_depth,
      )
    }
    if has_delay {
      mix_voice_into_send_bus(
        mono_buffer,
        slot_samples,
        delay_send,
        left_gain,
        right_gain,
        Float::from_double(frame.delay_send(graph)),
        active_duck,
        duck_depth,
      )
    }
    // Reclaim voices whose envelope has finished, whether in Release
    // or Active (e.g. sustain=0 decay completed). Without this check,
    // silent voices accumulate as zombies and force audible steals.
    if graph.has_finished() {
      slot.state = VoiceState::Idle
    }
  }
  sanitized += @dsp.sanitize_buffer(output.left().mut_view(end=sample_count)) +
    @dsp.sanitize_buffer(output.right().mut_view(end=sample_count))
  if has_reverb {
    sanitized += @dsp.sanitize_buffer(
        reverb_send.left().mut_view(end=sample_count),
      ) +
      @dsp.sanitize_buffer(reverb_send.right().mut_view(end=sample_count))
  }
  if has_delay {
    sanitized += @dsp.sanitize_buffer(
        delay_send.left().mut_view(end=sample_count),
      ) +
      @dsp.sanitize_buffer(delay_send.right().mut_view(end=sample_count))
  }
  self.last_sanitized_count = sanitized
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
  let mut best_releasing : Int32? = None
  let mut best_releasing_order = @int.MAX_VALUE
  for i = 0; i < max_voices; i = i + 1 {
    if self.slots[i].state is VoiceState::Releasing &&
      self.slots[i].allocation_order < best_releasing_order {
      best_releasing = Some(i)
      best_releasing_order = self.slots[i].allocation_order
    }
  }
  if best_releasing is Some(slot) {
    return slot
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
/// Reassign the sounding slots' allocation orders to 0, 1, 2, ... in their
/// order, and continue the pool's counter after them. Called when the
/// counter is about to overflow; keeps oldest-first stealing correct.
/// Allocates nothing.
fn VoicePool::compact_allocation_orders(self : VoicePool) -> Unit {
  let slots = self.slots
  let mut rank = 0
  let mut floor : Int32? = None
  while true {
    let mut next : Int32? = None
    for index in 0..<slots.length() {
      let order = slots[index].allocation_order
      if !(slots[index].state is VoiceState::Idle) &&
        !(floor is Some(lowest) && order <= lowest) &&
        !(next is Some(chosen) && order >= slots[chosen].allocation_order) {
        next = Some(index)
      }
    }
    guard next is Some(oldest) else { break }
    floor = Some(slots[oldest].allocation_order)
    slots[oldest].allocation_order = rank
    rank += 1
  }
  self.next_allocation_order = rank
}

///|
/// Give `slot` the prepared graph, which its note's onset started, with no
/// followers. Nothing carries over from the slot's previous note.
fn VoiceSlot::begin(self : VoiceSlot) -> Unit {
  let voicing = self.prepared
  self.playing = voicing
  self.addressed = voicing.graph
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
/// Gate timing selected by the instrument. Release continues after gate-off.
#derive(Debug, Eq)
pub(all) enum NoteGate {
  /// The gate lasts the event.
  EventEnd
  /// The gate lasts `NoteOnResult::seconds` seconds.
  AfterSeconds
}

///|
pub extend NoteGate with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NoteGate with Eq::{not_equal, equal}

///|
/// Outcome status of `VoicePool::note_on`.
#derive(Debug, Eq)
pub(all) enum NoteOnStatus {
  /// A voice started; `NoteOnResult` carries its handle and gate timing.
  Started
  /// The voice's patch refused an onset control (`VoicePool::last_rejection`).
  PatchRejected
  /// The held note's attack or hold value was invalid (`VoicePool::last_rejection`).
  InvalidHeldValue
}

///|
pub fn NoteOnStatus::is_started(self : NoteOnStatus) -> Bool {
  self is Started
}

///|
pub extend NoteOnStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NoteOnStatus with Eq::{not_equal, equal}

///|
pub impl Show for NoteOnStatus with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend NoteOnStatus with Show::{to_string, output}

///|
/// Unboxed outcome of `VoicePool::note_on`.
/// When `status` is `Started`, `handle`, `gate`, and `seconds` (when `gate` is
/// `AfterSeconds`) describe the started voice. Otherwise,
/// `VoicePool::last_rejection` holds the structured refusal details off the
/// audio thread.
#valtype
#derive(Debug, Eq)
pub struct NoteOnResult {
  status : NoteOnStatus
  handle : VoiceHandle
  gate : NoteGate
  seconds : Double
}

///|
fn NoteOnResult::rejected(status : NoteOnStatus) -> NoteOnResult {
  {
    status,
    handle: VoiceHandle::from_parts(slot=-1, generation=-1),
    gate: EventEnd,
    seconds: 0.0,
  }
}

///|
/// Whether `note_on` started a voice.
pub fn NoteOnResult::is_started(self : NoteOnResult) -> Bool {
  self.status is Started
}
