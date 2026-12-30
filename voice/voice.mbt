///|
using @dsp {type DspContext, type MutStereoView}

///|
using @graph {
  type BoundTarget,
  type Patch,
  type ControlBatch,
  type ControlBatchError,
  type ParamHandle,
  type GateHandle,
  type PatchRuntime,
  type PatchCompileError,
  type PatchRejection,
}

///|
using @value {type ControlValue}

///|
let empty_float_array : FixedArray[Float] = []

///|
#derive(Eq, Debug)
pub(all) enum VoiceState {
  Idle
  Active
  Releasing
}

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
pub impl Show for VoiceHandle with fn output(self, logger) {
  logger <+ "VoiceHandle(slot=\{self.slot()}, generation=\{self.generation()})"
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
/// A per-voice mixer-strip parameter owned by `VoicePool` (gain, equal-power
/// pan, reverb/delay post-pan send levels, and sidechain ducking depth).
#derive(Debug, Eq)
pub(all) enum VoiceMixParam {
  Gain
  Pan
  ReverbSend
  DelaySend
  Duck
}

///|
pub impl Show for VoiceMixParam with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceMixParam with Show::{to_string, output}

///|
const MAX_FINITE_FLOAT_INPUT : Double = 0x1.fffffefffffffp127

///|
const MIX_GAIN : UInt32 = 1U

///|
const MIX_PAN : UInt32 = 2U

///|
const MIX_REVERB : UInt32 = 4U

///|
const MIX_DELAY : UInt32 = 8U

///|
const MIX_DUCK : UInt32 = 16U

///|
/// Whether a mix can have `value`. A note does not start with another, and one that
/// sounds keeps its last.
#internal(scheduler)
pub fn VoiceMixParam::accepts(self : VoiceMixParam, value : Double) -> Bool {
  match self {
    Gain => value >= 0.0 && value <= MAX_FINITE_FLOAT_INPUT
    Pan => @dsp.PanPosition::is_valid(value)
    ReverbSend | DelaySend | Duck => value >= 0.0 && value <= 1.0
  }
}

///|
#internal(scheduler)
pub fn VoiceMixParam::default_value(self : VoiceMixParam) -> Double {
  match self {
    Gain => 1.0
    Pan | ReverbSend | DelaySend | Duck => 0.0
  }
}

///|
/// Return the first `VoiceMixParam` in `mask` that rejects `value`, or `None`.
fn first_rejected_mix_param(mask : UInt32, value : Double) -> VoiceMixParam? {
  if (mask & MIX_GAIN) != 0U && !VoiceMixParam::Gain.accepts(value) {
    return Some(Gain)
  }
  if (mask & MIX_PAN) != 0U && !VoiceMixParam::Pan.accepts(value) {
    return Some(Pan)
  }
  if (mask & MIX_REVERB) != 0U && !VoiceMixParam::ReverbSend.accepts(value) {
    return Some(ReverbSend)
  }
  if (mask & MIX_DELAY) != 0U && !VoiceMixParam::DelaySend.accepts(value) {
    return Some(DelaySend)
  }
  if (mask & MIX_DUCK) != 0U && !VoiceMixParam::Duck.accepts(value) {
    return Some(Duck)
  }
  None
}

///|
/// Failure modes for VoicePool construction and patch replacement.
#derive(Eq, Debug)
pub(all) suberror VoicePoolError {
  InvalidMaxVoices
  /// No note would open or close this envelope.
  UngatedEnvelope(Int32)
  /// Closing a note's gates would set this target.
  GateKeyNotGate(BoundTarget)
  /// The pool's gate key was also configured as a voice mixer-strip key.
  GateKeyMixConflict(VoiceMixParam)
  /// The patch's graph does not compile into a voice.
  CompileRejected(PatchCompileError)
}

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
  /// The voice's patch or mixer strip refused a control.
  PatchRejected
}

///|
pub fn VoiceStatus::is_applied(self : VoiceStatus) -> Bool {
  self is Applied
}

///|
pub impl Show for VoiceStatus with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceStatus with Show::{to_string, output}

///|
/// What a pool's last refused voice control was: its `last_rejection`.
#derive(Debug, Eq)
pub(all) enum VoiceRejection[K] {
  InvalidVoiceHandle(VoiceHandle)
  Patch(PatchRejection[K])
  InvalidMixValue(K, VoiceMixParam, Double, entry~ : Int32?)
  CapacityExceeded
}

///|
pub impl[K : @debug.Debug] Show for VoiceRejection[K] with fn output(
  self,
  logger,
) {
  logger.write_string(@debug.to_string(self))
}

///|
/// Which voice control a pool refused last.
priv enum Refused {
  /// A handle that names no sounding voice.
  Stale
  /// A control the voice's graph refused, recording why.
  ByGraph
  /// A write of the pool's gate key by key.
  GateKey
  /// A write of an unbound key by key.
  UnboundKey
  /// An out-of-range handle in a staged `VoiceControlBatch`.
  UnknownHandle
  /// A voice mixer-strip parameter rejected an out-of-range or non-finite value.
  InvalidMix
  /// A staged `VoiceControlBatch` overflowed its capacity.
  Overflow
}

///|
/// Where a pool records its last refused voice control. It is made with the
/// pool, and a refusal overwrites it in place, allocating nothing: the graph
/// it keeps is a reference to an existing one.
priv struct Refusal[K] {
  mut refused : Refused?
  mut handle : VoiceHandle
  /// For a control a voice's graph refused, that graph, which records why
  /// (`PatchRuntime::last_rejection`).
  mut graph : PatchRuntime[K]
  /// For `UnknownHandle` or `InvalidMix`, the index in the staged update (if any).
  mut entry : Int32?
  /// For `InvalidMix`, the rejecting mixer parameter and rejected value.
  mut mix_param : VoiceMixParam
  mut mix_value : Double
  /// For `UnboundKey` or `InvalidMix`, the rejecting key (capacity 1, zero-alloc).
  key_slot : Array[K]
}

///|
fn[K] Refusal::Refusal(graph : PatchRuntime[K]) -> Refusal[K] {
  {
    refused: None,
    handle: VoiceHandle(0L),
    graph,
    entry: None,
    mix_param: Gain,
    mix_value: 0.0,
    key_slot: Array(capacity=1),
  }
}

///|
/// Record that `handle` names no sounding voice.
fn[K] Refusal::stale(self : Refusal[K], handle : VoiceHandle) -> VoiceStatus {
  self.handle = handle
  self.refused = Some(Stale)
  InvalidVoiceHandle
}

///|
/// Record that `graph` refused a control, and recorded why.
fn[K] Refusal::refused_by(
  self : Refusal[K],
  graph : PatchRuntime[K],
) -> VoiceStatus {
  self.graph = graph
  self.refused = Some(ByGraph)
  PatchRejected
}

///|
/// Record that a voice control wrote the pool's gate key by key.
fn[K] Refusal::gate_write(self : Refusal[K]) -> VoiceStatus {
  self.refused = Some(GateKey)
  PatchRejected
}

///|
/// Record that a voice control wrote an unbound key by key.
fn[K] Refusal::unbound_key(self : Refusal[K], key : K) -> VoiceStatus {
  self.key_slot.clear()
  self.key_slot.push(key)
  self.entry = None
  self.refused = Some(UnboundKey)
  PatchRejected
}

///|
/// Record that a staged update carried an invalid handle.
fn[K] Refusal::unknown_handle(self : Refusal[K], entry : Int32?) -> VoiceStatus {
  self.entry = entry
  self.refused = Some(UnknownHandle)
  PatchRejected
}

///|
/// Record that a voice mixer-strip parameter refused `value`.
fn[K] Refusal::invalid_mix(
  self : Refusal[K],
  key : K,
  param : VoiceMixParam,
  value : Double,
  entry : Int32?,
) -> VoiceStatus {
  self.key_slot.clear()
  self.key_slot.push(key)
  self.mix_param = param
  self.mix_value = value
  self.entry = entry
  self.refused = Some(InvalidMix)
  PatchRejected
}

///|
/// Record that a staged `VoiceControlBatch` overflowed its capacity.
fn[K] Refusal::overflow(self : Refusal[K]) -> VoiceStatus {
  self.entry = None
  self.refused = Some(Overflow)
  PatchRejected
}

///|
/// The last recorded refusal, or `None` before the first. Allocates.
fn[K] Refusal::details(self : Refusal[K], gate_key : K?) -> VoiceRejection[K]? {
  guard self.refused is Some(refused) else { return None }
  let details : VoiceRejection[K] = match refused {
    Stale => InvalidVoiceHandle(self.handle)
    ByGraph => Patch(self.graph.last_rejection().unwrap())
    GateKey => Patch(UnknownKey(key=gate_key.unwrap(), entry=None))
    UnboundKey => Patch(UnknownKey(key=self.key_slot[0], entry=self.entry))
    UnknownHandle => Patch(UnknownHandle(entry=self.entry))
    InvalidMix =>
      InvalidMixValue(
        self.key_slot[0],
        self.mix_param,
        self.mix_value,
        entry=self.entry,
      )
    Overflow => CapacityExceeded
  }
  Some(details)
}

///|
/// Typed zero-cost handle addressing a control key `K` of a `VoicePool`
/// (either a DSP graph parameter, a voice mixer-strip parameter, or both).
/// Resolve it once with `VoicePool::control`.
#derive(Debug, Eq)
#valtype
#warnings("-unused_type_variable")
struct VoiceControlHandle[K] {
  index : Int32
}

///|
/// Staged typed control writes for voices of a `VoicePool`, checked whole and
/// then applied in order by `VoicePool::apply` or `VoiceSelection::apply`.
/// Its capacity is fixed at construction off the audio thread; `clear` and
/// `set` allocate nothing.
///
/// Staging methods return `Unit` so calls cascade with `..`:
/// `pool.apply(voice, batch..clear()..set(cutoff, 1200.0)..set(pan, -0.25))`.
#warnings("-unused_type_variable")
struct VoiceControlBatch[K] {
  indices : FixedArray[Int32]
  values : FixedArray[Double]
  mut len : Int32
  mut overflowed : Bool
}

///|
/// An empty staged batch with fixed `capacity`.
pub fn[K] VoiceControlBatch::VoiceControlBatch(
  capacity~ : Int32,
) -> VoiceControlBatch[K] raise ControlBatchError {
  if capacity < 0 {
    raise NegativeCapacity(capacity)
  }
  {
    indices: FixedArray::make(capacity, -1),
    values: FixedArray::make(capacity, 0.0),
    len: 0,
    overflowed: false,
  }
}

///|
/// Empty the batch and clear any overflow poison. Allocates nothing.
pub fn[K] VoiceControlBatch::clear(self : VoiceControlBatch[K]) -> Unit {
  self.len = 0
  self.overflowed = false
}

///|
/// Stage `value` for `handle`. Writing past capacity poisons the batch until
/// `clear` (`is_overflowed() == true`), causing `apply` to report
/// `CapacityExceeded`. Allocates nothing.
#alias("_[_]=_")
pub fn[K] VoiceControlBatch::set(
  self : VoiceControlBatch[K],
  handle : VoiceControlHandle[K],
  value : Double,
) -> Unit {
  if self.len >= self.indices.length() {
    self.overflowed = true
    return
  }
  self.indices[self.len] = handle.index
  self.values[self.len] = value
  self.len += 1
}

///|
/// Number of staged entries.
pub fn[K] VoiceControlBatch::length(self : VoiceControlBatch[K]) -> Int32 {
  self.len
}

///|
/// Maximum number of entries this batch can hold.
pub fn[K] VoiceControlBatch::capacity(self : VoiceControlBatch[K]) -> Int32 {
  self.indices.length()
}

///|
/// Whether this batch has reached its capacity.
pub fn[K] VoiceControlBatch::is_full(self : VoiceControlBatch[K]) -> Bool {
  self.len >= self.indices.length()
}

///|
/// Whether a write exceeded this batch's capacity since its last `clear`.
pub fn[K] VoiceControlBatch::is_overflowed(self : VoiceControlBatch[K]) -> Bool {
  self.overflowed
}

///|
/// Per-voice mixer-strip state owned directly by each voice slot.
priv struct VoiceFrame {
  mut gain : Double
  mut pan : Double
  mut reverb_send : Double
  mut delay_send : Double
  mut duck : Double
  /// A voice can change width between pan changes. Cache both laws so
  /// the mixer only selects a pair and never recomputes the trig.
  mut pan_gains : @dsp.StereoGains
  mut balance_gains : @dsp.StereoGains
}

///|
let centered_gains : @dsp.StereoGains = @dsp.PanPosition::assume_valid(0.0).gains()

///|
let centered_balance : @dsp.StereoGains = @dsp.PanPosition::assume_valid(0.0).balance()

///|
fn VoiceFrame::default() -> VoiceFrame {
  {
    gain: 1.0,
    pan: 0.0,
    reverb_send: 0.0,
    delay_send: 0.0,
    duck: 0.0,
    pan_gains: centered_gains,
    balance_gains: centered_balance,
  }
}

///|
fn VoiceFrame::set_pan(self : VoiceFrame, value : Double) -> Unit {
  if self.pan != value {
    let pan = @dsp.PanPosition::assume_valid(value)
    self.pan = value
    self.pan_gains = pan.gains()
    self.balance_gains = pan.balance()
  }
}

///|
fn VoiceFrame::reset(self : VoiceFrame) -> Unit {
  self.gain = 1.0
  self.pan = 0.0
  self.pan_gains = centered_gains
  self.balance_gains = centered_balance
  self.reverb_send = 0.0
  self.delay_send = 0.0
  self.duck = 0.0
}

///|
/// Apply a validated `value` to every mixer parameter selected by `mask`.
/// Allocates nothing.
fn VoiceFrame::apply_mask(
  self : VoiceFrame,
  mask : UInt32,
  value : Double,
) -> Unit {
  if (mask & MIX_GAIN) != 0U {
    self.gain = value
  }
  if (mask & MIX_PAN) != 0U {
    self.set_pan(value)
  }
  if (mask & MIX_REVERB) != 0U {
    self.reverb_send = value
  }
  if (mask & MIX_DELAY) != 0U {
    self.delay_send = value
  }
  if (mask & MIX_DUCK) != 0U {
    self.duck = value
  }
}

///|
/// Optional control keys bound to a voice pool's five built-in mixer-strip
/// parameters (`gain`, `pan`, `reverb_send`, `delay_send`, and `duck`).
#derive(Eq, Debug)
pub struct VoiceMixKeys[K] {
  gain : K?
  pan : K?
  reverb_send : K?
  delay_send : K?
  duck : K?
}

///|
/// Creates a `VoiceMixKeys` binding any subset of the five built-in
/// mixer-strip parameters (`gain`, `pan`, `reverb_send`, `delay_send`, `duck`).
pub fn[K] VoiceMixKeys::VoiceMixKeys(
  gain? : K,
  pan? : K,
  reverb_send? : K,
  delay_send? : K,
  duck? : K,
) -> VoiceMixKeys[K] {
  { gain, pan, reverb_send, delay_send, duck, }
}

///|
fn[K : Eq] VoiceMixKeys::mask_of(self : VoiceMixKeys[K], key : K) -> UInt32 {
  let mut mask = 0U
  if self.gain is Some(k) && k == key {
    mask = mask | MIX_GAIN
  }
  if self.pan is Some(k) && k == key {
    mask = mask | MIX_PAN
  }
  if self.reverb_send is Some(k) && k == key {
    mask = mask | MIX_REVERB
  }
  if self.delay_send is Some(k) && k == key {
    mask = mask | MIX_DELAY
  }
  if self.duck is Some(k) && k == key {
    mask = mask | MIX_DUCK
  }
  mask
}

///|
/// Whether one of its keys is `key`.
#internal(scheduler)
pub fn[K : Eq] VoiceMixKeys::contains(self : VoiceMixKeys[K], key : K) -> Bool {
  self.mask_of(key) != 0U
}

///|
/// The value of the parameter that `key` sets, until it does.
#internal(scheduler)
pub fn[K : Eq] VoiceMixKeys::default_value(
  self : VoiceMixKeys[K],
  key : K,
) -> Double? {
  let mask = self.mask_of(key)
  if (mask & MIX_GAIN) != 0U {
    Some(VoiceMixParam::Gain.default_value())
  } else if mask != 0U {
    Some(0.0)
  } else {
    None
  }
}

///|
/// Every key that a pool of `patch` with these keys binds, those of `patch` first.
#internal(scheduler)
pub fn[K : Eq] VoiceMixKeys::keys_with(
  self : VoiceMixKeys[K],
  patch : Patch[K],
) -> ReadOnlyArray[K] {
  let keys = patch.bindings().keys().iter().to_array()
  self.append_missing_keys(keys)
  ReadOnlyArray::from_array(keys)
}

///|
fn[K : Eq] VoiceMixKeys::check_gate_conflict(
  self : VoiceMixKeys[K],
  gate_key : K?,
) -> Unit raise VoicePoolError {
  guard gate_key is Some(gk) else { return }
  if self.gain is Some(k) && k == gk {
    raise GateKeyMixConflict(Gain)
  }
  if self.pan is Some(k) && k == gk {
    raise GateKeyMixConflict(Pan)
  }
  if self.reverb_send is Some(k) && k == gk {
    raise GateKeyMixConflict(ReverbSend)
  }
  if self.delay_send is Some(k) && k == gk {
    raise GateKeyMixConflict(DelaySend)
  }
  if self.duck is Some(k) && k == gk {
    raise GateKeyMixConflict(Duck)
  }
}

///|
fn[K : Eq] VoiceMixKeys::append_missing_keys(
  self : VoiceMixKeys[K],
  keys : Array[K],
) -> Unit {
  if self.gain is Some(k) && !keys.contains(k) {
    keys.push(k)
  }
  if self.pan is Some(k) && !keys.contains(k) {
    keys.push(k)
  }
  if self.reverb_send is Some(k) && !keys.contains(k) {
    keys.push(k)
  }
  if self.delay_send is Some(k) && !keys.contains(k) {
    keys.push(k)
  }
  if self.duck is Some(k) && !keys.contains(k) {
    keys.push(k)
  }
}

///|
fn[K : Eq] build_pool_key_table(
  patch : Patch[K],
  mix_keys : VoiceMixKeys[K],
) -> (ReadOnlyArray[K], FixedArray[ParamHandle[K]?], FixedArray[UInt32]) {
  let pool_keys = mix_keys.keys_with(patch)
  let slots = FixedArray::makei(pool_keys.length(), index => {
    patch.control(pool_keys[index])
  })
  let mix_masks = FixedArray::makei(pool_keys.length(), index => {
    mix_keys.mask_of(pool_keys[index])
  })
  (pool_keys, slots, mix_masks)
}

///|
/// A graph prepared for one patch, and what the voice playing it follows.
priv struct Voicing[K] {
  patch : Patch[K]
  /// The graph, keyed writes addressed by the slots of `patch`.
  graph : PatchRuntime[K]
  /// `graph` for the values of followed buses, whose refusals are not the
  /// pool's.
  follows : PatchRuntime[K]
  /// Unified key table for this voicing: `patch` keys followed by mixer-only keys.
  keys : ReadOnlyArray[K]
  /// The graph slot of each key in `keys`, or `None` for gate / mixer-only keys.
  slots : FixedArray[ParamHandle[K]?]
  /// The mixer-strip bitmask of each key in `keys`.
  mix_masks : FixedArray[UInt32]
  /// The slot of the pool's gate key, or `None` when the graph has no envelope to gate.
  gate : GateHandle[K]?
  frame : VoiceFrame
  /// Indices into `keys` of keys this voice tracks for pushed follow updates.
  tracked : FixedArray[Int32]
  mut count : Int32
  /// By index in `keys`: the value last applied from that key's bus, absent
  /// until its note starts.
  lasts : FixedArray[ControlValue]
}

///|
fn[K : Eq] Voicing::Voicing(
  patch : Patch[K],
  keys : ReadOnlyArray[K],
  slots : FixedArray[ParamHandle[K]?],
  mix_masks : FixedArray[UInt32],
  gate : GateHandle[K]?,
  graph : PatchRuntime[K],
) -> Voicing[K] {
  {
    patch,
    graph,
    follows: graph.rebind(patch),
    keys,
    slots,
    mix_masks,
    gate,
    frame: VoiceFrame::default(),
    tracked: FixedArray::make(keys.length(), 0),
    count: 0,
    lasts: FixedArray::make(keys.length(), ControlValue::absent()),
  }
}

///|
priv struct VoiceSlot[K] {
  /// Its position in the pool, which handles carry.
  index : Int32
  /// What the slot's current or last note plays.
  mut playing : Voicing[K]
  /// What its next note plays, prepared for the pool's patch; `playing`
  /// once a note claims the slot.
  mut prepared : Voicing[K]
  /// `playing.graph` addressed by the slots of the pool's patch, which a
  /// staged batch names.
  mut addressed : PatchRuntime[K]
  mut state : VoiceState
  mut generation : Int32
  mut allocation_order : Int32
  /// The effect that it plays into, if that is not the mix.
  mut plays_into : EffectFeed?
}

///|
fn[K] VoiceSlot::VoiceSlot(index : Int32, voicing : Voicing[K]) -> VoiceSlot[K] {
  {
    index,
    playing: voicing,
    prepared: voicing,
    addressed: voicing.graph,
    state: VoiceState::Idle,
    generation: 0,
    allocation_order: 0,
    plays_into: None,
  }
}

///|
fn[K] VoiceSlot::is_handle_valid(
  self : VoiceSlot[K],
  handle : VoiceHandle,
) -> Bool {
  handle.generation() == self.generation
}

///|
/// A polyphonic pool of voices playing one bound patch, generic over control key `K`.
struct VoicePool[K] {
  slots : FixedArray[VoiceSlot[K]]
  mut patch : Patch[K]
  /// The control key reserved for opening/closing voice gates, if any.
  gate_key : K?
  /// Optional control keys bound to the pool's mixer-strip parameters.
  mix_keys : VoiceMixKeys[K]
  /// Unified key table for the pool's current patch + mixer keys.
  mut pool_keys : ReadOnlyArray[K]
  mut pool_slots : FixedArray[ParamHandle[K]?]
  mut pool_mix_masks : FixedArray[UInt32]
  /// A note's onset values for the graph, staged by the slots of `patch`.
  mut onset : ControlBatch[K]
  /// A note's onset values for the mixer strip (Gain, Pan, ReverbSend, DelaySend, Duck).
  onset_mix_values : FixedArray[Double]
  onset_mix_present : FixedArray[Bool]
  context : DspContext
  mut next_allocation_order : Int32
  mut last_sanitized_count : Int32
  /// Why the last voice control it refused was refused.
  refusal : Refusal[K]
  /// Optional shared post-voice body (1 instance per pool, rings out across voices).
  body : PatchRuntime[K]?
  /// Keys bound on `body` and their pre-resolved handles for zero-alloc onset routing.
  body_keys : ReadOnlyArray[K]
  body_handles : FixedArray[ParamHandle[K]]
  body_onset : ControlBatch[K]
  /// Pre-allocated scratch buffers feeding `body` without audio-thread allocations.
  body_left : @dsp.AudioBuffer
  body_right : @dsp.AudioBuffer
  /// Set while a host observes the voices.
  mut tap : (VoiceSlice, (VoiceSlice) -> Unit)?
}

///|
/// What one voice adds to the dry bus over one stretch of rendering: its audio
/// after gain, pan and ducking, and the shares it sends to the reverb and the
/// delay. A shared body, the effects and the master come after this point.
/// Borrowed: the next voice overwrites it.
pub struct VoiceSlice {
  /// The voice's position in its pool.
  mut slot : Int32
  mut frames : Int32
  mut reverb_send : Double
  mut delay_send : Double
  priv buffer : @dsp.StereoBuffer
  /// All of `buffer`, made once because a view is a construction on Wasm-GC.
  priv bus : MutStereoView
}

///|
#internal(scheduler)
pub fn VoiceSlice::VoiceSlice(context : DspContext) -> VoiceSlice {
  let buffer = context.make_stereo_buffer()
  {
    slot: 0,
    frames: 0,
    reverb_send: 0.0,
    delay_send: 0.0,
    buffer,
    bus: buffer.mut_view(end=context.block_size),
  }
}

///|
/// The left sample at `index`, below `frames`. Always finite.
pub fn VoiceSlice::left(self : VoiceSlice, index : Int32) -> Float {
  self.buffer.left[index]
}

///|
/// The right sample at `index`, below `frames`. Always finite.
pub fn VoiceSlice::right(self : VoiceSlice, index : Int32) -> Float {
  self.buffer.right[index]
}

///|
/// Fill the slice with what each voice adds while `process` renders it, and
/// pass it to the function. Pools that render in turn can share a slice.
/// `None` stops. The function runs on the render path and must not allocate.
#internal(scheduler)
pub fn[K] VoicePool::observe_voices(
  self : VoicePool[K],
  tap : (VoiceSlice, (VoiceSlice) -> Unit)?,
) -> Unit {
  self.tap = tap
}

///|
/// Whether a pool can open and close all envelopes of `patch`, or why not.
fn[K : Eq] check_gates(
  patch : Patch[K],
  gate_key : K?,
  mix_keys : VoiceMixKeys[K],
) -> Unit raise VoicePoolError {
  mix_keys.check_gate_conflict(gate_key)
  let gates = match gate_key {
    Some(gk) => patch.bindings().bindings(gk)
    None => None
  }
  if gates is Some(targets) {
    for target in targets {
      guard target is Gate(_) else { raise GateKeyNotGate(target) }
    }
  }
  for node in patch.envelope_nodes() {
    guard gates is Some(targets) &&
      targets.iter().any(target => target is Gate(gate) && gate.node() == node) else {
      raise UngatedEnvelope(node)
    }
  }
}

///|
/// Refuse what the constructor would refuse, without making the voices.
pub fn[K : Eq] VoicePool::check(
  patch : Patch[K],
  context : DspContext,
  max_voices~ : Int32 = 32,
  gate_key? : K,
  mix~ : VoiceMixKeys[K] = VoiceMixKeys(),
  body? : Patch[K],
) -> Unit raise VoicePoolError {
  guard max_voices > 0 else { raise InvalidMaxVoices }
  check_gates(patch, gate_key, mix)
  for each in [Some(patch), body] {
    guard each is Some(patch) else { continue }
    patch.check(context) catch {
      error => raise CompileRejected(error)
    }
  }
}

///|
/// Graphs for `count` voices of `patch`.
fn[K : Eq] prepare_voicings(
  patch : Patch[K],
  context : DspContext,
  count : Int32,
  gate_key : K?,
  mix_keys : VoiceMixKeys[K],
) -> (
  Array[Voicing[K]],
  ReadOnlyArray[K],
  FixedArray[ParamHandle[K]?],
  FixedArray[UInt32],
) raise VoicePoolError {
  check_gates(patch, gate_key, mix_keys)
  let (pool_keys, slots, mix_masks) = build_pool_key_table(patch, mix_keys)
  let gate = match gate_key {
    Some(gk) => patch.gate_control(gk)
    None => None
  }
  let first = PatchRuntime(patch, context) catch {
    error => raise CompileRejected(error)
  }
  let voicings = Array::makei(count, i => {
    // Working the graph out takes longer than making its state.
    let graph = if i == 0 { first } else { first.another() }
    Voicing(patch, pool_keys, slots, mix_masks, gate, graph)
  })
  (voicings, pool_keys, slots, mix_masks)
}

///|
/// A batch taking one write for each key `patch` binds.
fn[K] onset_batch(patch : Patch[K]) -> ControlBatch[K] {
  ControlBatch(capacity=patch.bindings().keys().length()) catch {
    NegativeCapacity(_) => abort("a key count is not negative")
  }
}

///|
fn[K : Eq] VoicePool::is_gate_key(self : VoicePool[K], key : K) -> Bool {
  match self.gate_key {
    Some(gate_key) => key == gate_key
    None => false
  }
}

///|
/// A pool of `max_voices` voices of `patch`, each with its graph compiled, so
/// starting a note never compiles. When `patch` contains envelopes, pass
/// `gate_key` naming the key bound to their gates; the pool owns that key and
/// refuses external writes to it. Pass `mix` (`VoiceMixKeys`) to bind control
/// keys to the voice's built-in mixer strip.
pub fn[K : Eq] VoicePool::VoicePool(
  patch : Patch[K],
  context : DspContext,
  max_voices~ : Int32 = 32,
  gate_key? : K,
  mix~ : VoiceMixKeys[K] = VoiceMixKeys(),
  body? : Patch[K],
) -> VoicePool[K] raise VoicePoolError {
  guard max_voices > 0 else { raise InvalidMaxVoices }
  let (voicings, pool_keys, pool_slots, pool_mix_masks) = prepare_voicings(
    patch, context, max_voices, gate_key, mix,
  )
  let (compiled_body, body_keys, body_handles, body_onset) = match body {
    Some(body_patch) => {
      let runtime = PatchRuntime(body_patch, context) catch {
        error => raise CompileRejected(error)
      }
      let keys = body_patch.bindings().keys()
      let resolved_keys : Array[K] = []
      let resolved_handles : Array[ParamHandle[K]] = []
      for key in keys {
        if runtime.control(key) is Some(handle) {
          resolved_keys.push(key)
          resolved_handles.push(handle)
        }
      }
      let batch = ControlBatch(capacity=resolved_handles.length()) catch {
        NegativeCapacity(_) => abort("a key count is not negative")
      }
      (
        Some(runtime),
        ReadOnlyArray::from_array(resolved_keys),
        FixedArray::from_array(resolved_handles),
        batch,
      )
    }
    None => {
      let empty_batch : ControlBatch[K] = ControlBatch(capacity=0) catch {
        NegativeCapacity(_) => abort("0 is not negative")
      }
      (
        None,
        ReadOnlyArray::from_array([]),
        FixedArray::from_array([]),
        empty_batch,
      )
    }
  }
  let body_len = if compiled_body is Some(_) { context.block_size } else { 0 }
  {
    slots: FixedArray::makei(max_voices, i => VoiceSlot(i, voicings[i])),
    patch,
    gate_key,
    mix_keys: mix,
    pool_keys,
    pool_slots,
    pool_mix_masks,
    onset: onset_batch(patch),
    onset_mix_values: FixedArray::make(5, 0.0),
    onset_mix_present: FixedArray::make(5, false),
    context,
    next_allocation_order: 0,
    last_sanitized_count: 0,
    refusal: Refusal(voicings[0].graph),
    body: compiled_body,
    body_keys,
    body_handles,
    body_onset,
    body_left: @dsp.AudioBuffer::filled(body_len),
    body_right: @dsp.AudioBuffer::filled(body_len),
    tap: None,
  }
}

///|
/// Seconds of the past that the graphs of its voices have room for, with those of an
/// earlier patch that still sound.
pub fn[K] VoicePool::past(self : VoicePool[K]) -> Double {
  self.slots.fold(init=0.0, (sum, slot) => {
    let { playing, prepared, .. } = slot
    let earlier = if physical_equal(playing, prepared) {
      0.0
    } else {
      playing.patch.past()
    }
    sum + prepared.patch.past() + earlier
  })
}

///|
pub fn[K : Eq] VoicePool::body_control(
  self : VoicePool[K],
  key : K,
) -> ParamHandle[K]? {
  match self.body {
    Some(body) => body.control(key)
    None => None
  }
}

///|
pub fn[K] VoicePool::check_body(
  self : VoicePool[K],
  handle : ParamHandle[K],
  value : Double,
) -> @graph.ControlStatus {
  match self.body {
    Some(body) => body.check_handle(handle, value)
    None => UnknownHandle
  }
}

///|
pub fn[K] VoicePool::set_body(
  self : VoicePool[K],
  handle : ParamHandle[K],
  value : Double,
) -> @graph.ControlStatus {
  match self.body {
    Some(body) => body.set_handle(handle, value)
    None => UnknownHandle
  }
}

///|
/// Play `patch` from the next note on, with every voice's graph compiled
/// now; sounding voices finish on the patch they play. Raises as the
/// constructor does, changing nothing.
pub fn[K : Eq] VoicePool::set_patch(
  self : VoicePool[K],
  patch : Patch[K],
) -> Unit raise VoicePoolError {
  self.prepare_patch(patch).install()
}

///|
/// A patch that is ready to be the next one of a pool, with a graph for each voice.
#internal(scheduler)
struct PreparedPatch[K] {
  pool : VoicePool[K]
  patch : Patch[K]
  voicings : Array[Voicing[K]]
  keys : ReadOnlyArray[K]
  slots : FixedArray[ParamHandle[K]?]
  mix_masks : FixedArray[UInt32]
  mut is_installed : Bool
}

///|
/// The slow part of `set_patch`, which may come long before the change. It does not touch
/// what the pool plays. Raises as the constructor does.
#internal(scheduler)
pub fn[K : Eq] VoicePool::prepare_patch(
  self : VoicePool[K],
  patch : Patch[K],
) -> PreparedPatch[K] raise VoicePoolError {
  let (voicings, keys, slots, mix_masks) = prepare_voicings(
    patch,
    self.context,
    self.slots.length(),
    self.gate_key,
    self.mix_keys,
  )
  { pool: self, patch, voicings, keys, slots, mix_masks, is_installed: false, }
}

///|
/// Play it from the next note on; sounding voices finish on the patch they play. Once
/// only, as the pool then plays its graphs.
#internal(scheduler)
pub fn[K : Eq] PreparedPatch::install(self : PreparedPatch[K]) -> Unit {
  guard !self.is_installed else { abort("a prepared patch is installed once") }
  self.is_installed = true
  let { pool, patch, voicings, .. } = self
  for index, slot in pool.slots {
    slot.prepared = voicings[index]
    if slot.state is VoiceState::Idle {
      slot.playing = voicings[index]
      slot.addressed = voicings[index].graph
    } else {
      slot.addressed = slot.playing.graph.rebind(patch)
    }
  }
  pool.patch = patch
  pool.pool_keys = self.keys
  pool.pool_slots = self.slots
  pool.pool_mix_masks = self.mix_masks
  pool.onset = onset_batch(patch)
}

///|
/// The control handle of `key` in this pool (covering both the pool's patch
/// parameters and its mixer-strip keys), or `None` when `key` is unbound or is
/// the pool's gate key. `set_patch` may assign new handles.
pub fn[K : Eq] VoicePool::control(
  self : VoicePool[K],
  key : K,
) -> VoiceControlHandle[K]? {
  guard !self.is_gate_key(key) else { return None }
  for index in 0..<self.pool_keys.length() {
    if self.pool_keys[index] == key {
      if self.pool_slots[index] is Some(_) || self.pool_mix_masks[index] != 0U {
        return Some({ index, })
      }
      return None
    }
  }
  None
}

///|
/// Mark the waveforms this pool's sounding voices play in a scan of their
/// sample store (`SampleStore::scan`, ADR-0026). An idle voice plays
/// nothing until it is reset for its next note, so it marks nothing.
/// Allocates nothing.
pub fn[K] VoicePool::mark_samples(self : VoicePool[K]) -> Unit {
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.playing.graph.mark_samples()
    }
  }
}

///|
fn[S, K] no_follows(_ : S, _ : K) -> Bool {
  false
}

///|
fn[K] VoicePool::stage_mix_onset(
  self : VoicePool[K],
  mask : UInt32,
  value : Double,
) -> Unit {
  if (mask & MIX_GAIN) != 0U {
    self.onset_mix_values[0] = value
    self.onset_mix_present[0] = true
  }
  if (mask & MIX_PAN) != 0U {
    self.onset_mix_values[1] = value
    self.onset_mix_present[1] = true
  }
  if (mask & MIX_REVERB) != 0U {
    self.onset_mix_values[2] = value
    self.onset_mix_present[2] = true
  }
  if (mask & MIX_DELAY) != 0U {
    self.onset_mix_values[3] = value
    self.onset_mix_present[3] = true
  }
  if (mask & MIX_DUCK) != 0U {
    self.onset_mix_values[4] = value
    self.onset_mix_present[4] = true
  }
}

///|
fn[K] VoicePool::apply_staged_mix_onset(
  self : VoicePool[K],
  frame : VoiceFrame,
) -> Unit {
  frame.reset()
  if self.onset_mix_present[0] {
    frame.apply_mask(MIX_GAIN, self.onset_mix_values[0])
  }
  if self.onset_mix_present[1] {
    frame.apply_mask(MIX_PAN, self.onset_mix_values[1])
  }
  if self.onset_mix_present[2] {
    frame.apply_mask(MIX_REVERB, self.onset_mix_values[2])
  }
  if self.onset_mix_present[3] {
    frame.apply_mask(MIX_DELAY, self.onset_mix_values[3])
  }
  if self.onset_mix_present[4] {
    frame.apply_mask(MIX_DUCK, self.onset_mix_values[4])
  }
}

///|
fn[K : Eq, S] VoicePool::stage_note_on(
  self : VoicePool[K],
  source : S,
  read_value : (S, K) -> ControlValue,
) -> Bool {
  // Every prepared voicing compiles the pool's patch and shares its
  // slots, so one checks the onset for all.
  let voicing = self.slots[0].prepared
  let keys = voicing.keys
  let onset = self.onset
  onset.clear()
  self.onset_mix_present.fill(false)
  for index in 0..<keys.length() {
    let key = keys[index]
    guard !self.is_gate_key(key) else { continue }
    let value = read_value(source, key)
    if !value.is_absent() {
      let raw = value.unwrap_or(0.0)
      let mask = voicing.mix_masks[index]
      if voicing.slots[index] is Some(handle) {
        onset.set(handle, raw)
      }
      if mask != 0U {
        if first_rejected_mix_param(mask, raw) is Some(param) {
          // If an earlier graph entry in `onset` would also fail, let the graph
          // report the earlier failure first to preserve key-order reporting.
          if !(voicing.graph.check(onset) is Applied) {
            ignore(self.refusal.refused_by(voicing.graph))
            return false
          }
          ignore(self.refusal.invalid_mix(key, param, raw, None))
          return false
        }
        self.stage_mix_onset(mask, raw)
      }
    }
  }
  if voicing.gate is Some(gate) {
    onset.gate_on(gate)
  }
  if !(voicing.graph.check(onset) is Applied) {
    ignore(self.refusal.refused_by(voicing.graph))
    return false
  }
  if self.body is Some(body) {
    self.body_onset.clear()
    for i in 0..<self.body_keys.length() {
      let key = self.body_keys[i]
      let value = read_value(source, key)
      if !value.is_absent() {
        self.body_onset.set(self.body_handles[i], value.unwrap_or(0.0))
      }
    }
    if self.body_onset.length() > 0 && !(body.check(self.body_onset) is Applied) {
      ignore(self.refusal.refused_by(body))
      return false
    }
  }
  true
}

///|
/// Whether `note_on(source, value~)` would be admitted, claiming no voice and
/// changing none. When `false`, `last_rejection` records why. Allocates
/// nothing when `value` reads without allocating.
pub fn[K : Eq, S] VoicePool::check_note_on(
  self : VoicePool[K],
  source : S,
  value~ : (S, K) -> ControlValue,
) -> Bool {
  self.stage_note_on(source, value)
}

///|
/// Start a voice from `source`, refused as `check_note_on` refuses.
///
/// Each bound key's onset value is staged in key order, and the pool's gate
/// key = 1 last; keys this pool does not bind are ignored, and no onset value
/// writes the gate key. The voice's graph restarts from them
/// (`PatchRuntime::restart`) and its mixer frame resets to defaults plus any
/// staged mixer onset values.
///
/// Each non-gate bound key for which `follows(source, key)` returns `true` is
/// tracked while the voice sounds (release included) for updates pushed via
/// `push_follows` or `push_follows_all`; `value` is read once during staging
/// and again for each tracked key to seed its last-applied value. Allocates
/// nothing when `value` and `follows` read without allocating.
pub fn[K : Eq, S] VoicePool::note_on(
  self : VoicePool[K],
  source : S,
  value~ : (S, K) -> ControlValue,
  follows~ : (S, K) -> Bool = no_follows,
) -> NoteOnResult {
  guard self.stage_note_on(source, value) else { return PatchRejected }
  let slot = self.slots[self.find_slot()]
  let voicing = slot.prepared
  let keys = voicing.keys
  if !(voicing.graph.restart(self.onset) is Applied) {
    ignore(self.refusal.refused_by(voicing.graph))
    return PatchRejected
  }
  if self.body is Some(body) && self.body_onset.length() > 0 {
    ignore(body.apply(self.body_onset))
  }
  self.apply_staged_mix_onset(voicing.frame)
  slot.begin()
  for index in 0..<keys.length() {
    let key = keys[index]
    if !self.is_gate_key(key) && follows(source, key) {
      voicing.tracked[voicing.count] = index
      voicing.count += 1
      voicing.lasts[index] = value(source, key)
    }
  }
  self.activate(slot)
  Started(VoiceHandle::from_parts(slot=slot.index, generation=slot.generation))
}

///|
fn[K, S] VoiceSlot::push(
  self : VoiceSlot[K],
  source : S,
  value : (S, K) -> ControlValue,
) -> Bool {
  let generation = self.generation
  let playing = self.playing
  for j in 0..<playing.count {
    let index = playing.tracked[j]
    let v = value(source, playing.keys[index])
    if self.generation != generation || self.state is VoiceState::Idle {
      return false
    }
    playing.apply(index, v)
  }
  true
}

///|
/// Push followed values from `source` into the sounding voice behind `handle`,
/// applying only keys whose value changed. Returns `true` while the voice
/// still sounds (including release), and `false` once idle or for a stale
/// handle (including if `value` re-entrantly steals or silences the voice).
/// A value some target of its key refuses is not applied: the targets keep
/// their last value. Allocates nothing when `value` reads without allocating.
pub fn[K, S] VoicePool::push_follows(
  self : VoicePool[K],
  handle : VoiceHandle,
  source : S,
  value~ : (S, K) -> ControlValue,
) -> Bool {
  guard self.sounding_slot(handle) is Some(slot) else { return false }
  slot.push(source, value)
}

///|
/// Push followed values from a shared `source` into every sounding voice in
/// the pool (including releasing voices), applying only keys whose value
/// changed. Allocates nothing when `value` reads without allocating.
pub fn[K, S] VoicePool::push_follows_all(
  self : VoicePool[K],
  source : S,
  value~ : (S, K) -> ControlValue,
) -> Unit {
  for slot in self.slots {
    guard !(slot.state is VoiceState::Idle) else { continue }
    ignore(slot.push(source, value))
  }
}

///|
fn[K] Voicing::apply(
  voicing : Voicing[K],
  index : Int32,
  value : ControlValue,
) -> Unit {
  guard value != voicing.lasts[index] else { return }
  voicing.lasts[index] = value
  guard !value.is_absent() else { return }
  let raw = value.unwrap_or(0.0)
  let mask = voicing.mix_masks[index]
  if mask != 0U && first_rejected_mix_param(mask, raw) is Some(_) {
    return
  }
  match voicing.slots[index] {
    Some(handle) =>
      if !(voicing.follows.set_handle(handle, raw) is Applied) {
        return
      }
    None => ()
  }
  if mask != 0U {
    voicing.frame.apply_mask(mask, raw)
  }
}

///|
/// Release the voice behind `handle`.
pub fn[K] VoicePool::note_off(
  self : VoicePool[K],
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
/// Write the gate key = 0.
fn[K] Voicing::close_gates(self : Voicing[K]) -> Unit {
  if self.gate is Some(gate) {
    ignore(self.graph.set_gate_handle(gate, false))
  }
}

///|
/// Silence the voice behind `handle` at once; returns `Applied` when it stops,
/// otherwise why not. Allocates nothing.
pub fn[K] VoicePool::silence_voice(
  self : VoicePool[K],
  handle : VoiceHandle,
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  slot.playing.graph.reset()
  slot.playing.frame.reset()
  slot.retire()
  Applied
}

///|
fn[K] VoiceSlot::retire(self : VoiceSlot[K]) -> Unit {
  self.playing.count = 0
  self.state = VoiceState::Idle
}

///|
pub fn[K] VoicePool::has_followers(self : VoicePool[K]) -> Bool {
  for slot in self.slots {
    if slot.state is VoiceState::Idle {
      continue
    }
    if slot.playing.count > 0 {
      return true
    }
  }
  false
}

///|
pub fn[K] VoicePool::note_off_all(self : VoicePool[K]) -> Unit {
  for slot in self.slots {
    if slot.state is VoiceState::Active {
      slot.playing.close_gates()
      slot.state = VoiceState::Releasing
    }
  }
}

///|
pub fn[K] VoicePool::silence_all(self : VoicePool[K]) -> Unit {
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.playing.graph.reset()
      slot.playing.frame.reset()
      slot.retire()
    }
  }
  if self.body is Some(body) {
    body.reset()
  }
}

///|
/// Sounding voices of one pool chosen to take one staged batch together. It
/// has room for every voice of its pool, so filling it allocates nothing;
/// make it off the audio thread and reuse it.
struct VoiceSelection[K] {
  pool : VoicePool[K]
  /// By slot: whether its voice is chosen, and the handle naming it.
  chosen : FixedArray[Bool]
  handles : FixedArray[VoiceHandle]
  mut count : Int32
}

///|
/// An empty selection of `pool`'s voices.
pub fn[K] VoiceSelection::VoiceSelection(
  pool : VoicePool[K],
) -> VoiceSelection[K] {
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
pub fn[K] VoiceSelection::clear(self : VoiceSelection[K]) -> Unit {
  self.chosen.fill(false)
  self.count = 0
}

///|
/// Choose the voice behind `handle`; `Applied` when it sounds, otherwise why
/// not, recorded by the pool (`VoicePool::last_rejection`). A voice chosen
/// twice is chosen once. Allocates nothing.
pub fn[K] VoiceSelection::push(
  self : VoiceSelection[K],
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
pub fn[K] VoiceSelection::length(self : VoiceSelection[K]) -> Int32 {
  self.count
}

///|
/// Validate every entry of `batch` against `slot` without mutating state.
/// Allocates nothing.
fn[K] VoicePool::check_voice_batch(
  self : VoicePool[K],
  slot : VoiceSlot[K],
  batch : VoiceControlBatch[K],
) -> VoiceStatus {
  if batch.overflowed {
    return self.refusal.overflow()
  }
  let key_count = self.pool_keys.length()
  for entry in 0..<batch.len {
    let idx = batch.indices[entry]
    if idx < 0 || idx >= key_count {
      return self.refusal.unknown_handle(Some(entry))
    }
    let val = batch.values[entry]
    let mask = self.pool_mix_masks[idx]
    let graph_slot = self.pool_slots[idx]
    if graph_slot is None && mask == 0U {
      return self.refusal.unknown_handle(Some(entry))
    }
    if graph_slot is Some(handle) {
      if !(slot.addressed.check_handle(handle, val, entry~) is Applied) {
        return self.refusal.refused_by(slot.addressed)
      }
    }
    if mask != 0U {
      if first_rejected_mix_param(mask, val) is Some(param) {
        return self.refusal.invalid_mix(
          self.pool_keys[idx],
          param,
          val,
          Some(entry),
        )
      }
    }
  }
  Applied
}

///|
/// Apply a pre-validated `batch` to `slot`. Allocates nothing.
fn[K] VoicePool::apply_validated_batch(
  self : VoicePool[K],
  slot : VoiceSlot[K],
  batch : VoiceControlBatch[K],
) -> Unit {
  for entry in 0..<batch.len {
    let idx = batch.indices[entry]
    let val = batch.values[entry]
    if self.pool_slots[idx] is Some(handle) {
      ignore(slot.addressed.set_handle(handle, val))
    }
    let mask = self.pool_mix_masks[idx]
    if mask != 0U {
      slot.playing.frame.apply_mask(mask, val)
    }
  }
}

///|
/// Set a staged batch, addressed by the pool's handles (`VoicePool::control`),
/// on every chosen voice, or change nothing. Refused, in this order, when a
/// chosen voice no longer sounds or when a voice's graph or mixer strip
/// refuses it, voices checked in slot order; the first refusal is the error,
/// recorded by the pool (`VoicePool::last_rejection`). A voice of an earlier
/// patch takes each handle's key as its own patch binds it. Allocates nothing.
pub fn[K] VoiceSelection::apply(
  self : VoiceSelection[K],
  batch : VoiceControlBatch[K],
) -> VoiceStatus {
  let pool = self.pool
  for index, chosen in self.chosen {
    if chosen && pool.sounding_slot(self.handles[index]) is None {
      return pool.refusal.stale(self.handles[index])
    }
  }
  if batch.overflowed && self.count > 0 {
    return pool.refusal.overflow()
  }
  for index, chosen in self.chosen {
    if chosen {
      let status = pool.check_voice_batch(pool.slots[index], batch)
      guard status is Applied else { return status }
    }
  }
  for index, chosen in self.chosen {
    if chosen {
      pool.apply_validated_batch(pool.slots[index], batch)
    }
  }
  Applied
}

///|
/// Set `key` on an already-sounding voice, or change nothing when its graph
/// or mixer strip rejects the value. Allocates nothing.
pub fn[K : Eq] VoicePool::set(
  self : VoicePool[K],
  handle : VoiceHandle,
  key : K,
  value : Double,
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  guard !self.is_gate_key(key) else { return self.refusal.gate_write() }
  let graph_handle = slot.playing.patch.control(key)
  let mask = self.mix_keys.mask_of(key)
  if graph_handle is None && mask == 0U {
    return self.refusal.unbound_key(key)
  }
  if graph_handle is Some(h) {
    if !(slot.playing.graph.check_handle(h, value) is Applied) {
      return self.refusal.refused_by(slot.playing.graph)
    }
  }
  if mask != 0U {
    if first_rejected_mix_param(mask, value) is Some(param) {
      return self.refusal.invalid_mix(key, param, value, None)
    }
  }
  if graph_handle is Some(h) {
    ignore(slot.playing.graph.set_handle(h, value))
  }
  if mask != 0U {
    slot.playing.frame.apply_mask(mask, value)
  }
  Applied
}

///|
/// Set a staged batch, addressed by this pool's handles, on an already-sounding
/// voice, or change nothing: refused when the handle names no sounding voice
/// or when the voice's graph or mixer strip refuses a write.
/// `Applied` when applied. Allocates nothing.
pub fn[K] VoicePool::apply(
  self : VoicePool[K],
  handle : VoiceHandle,
  batch : VoiceControlBatch[K],
) -> VoiceStatus {
  guard self.sounding_slot(handle) is Some(slot) else {
    return self.refusal.stale(handle)
  }
  let status = self.check_voice_batch(slot, batch)
  guard status is Applied else { return status }
  self.apply_validated_batch(slot, batch)
  Applied
}

///|
/// What the last voice control this pool refused was: the stale handle or the
/// graph's / mixer's reason; `None` before the first refusal. Later successful
/// controls leave it. Allocates, so read it off the audio thread.
pub fn[K] VoicePool::last_rejection(self : VoicePool[K]) -> VoiceRejection[K]? {
  self.refusal.details(self.gate_key)
}

///|
/// Each target this pool's patch binds `key` to, in binding order;
/// `None` when the patch does not bind `key`.
pub fn[K : Eq] VoicePool::bindings(
  self : VoicePool[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  self.patch.bindings().bindings(key)
}

///|
/// Default value of `key` in this pool's patch or mixer strip, if bound.
pub fn[K : Eq] VoicePool::default_value(
  self : VoicePool[K],
  key : K,
) -> Double? {
  if self.patch.bindings().default_value(key) is Some(v) {
    return Some(v)
  }
  self.mix_keys.default_value(key)
}

///|
pub fn[K] VoicePool::voice_state(
  self : VoicePool[K],
  handle : VoiceHandle,
) -> VoiceState {
  match self.resolve_slot(handle) {
    None => VoiceState::Idle
    Some(slot) => slot.state
  }
}

///|
pub fn[K] VoicePool::active_voice_count(self : VoicePool[K]) -> Int32 {
  let mut count = 0
  for slot in self.slots {
    if !(slot.state is VoiceState::Idle) {
      count += 1
    }
  }
  count
}

///|
/// Whether `process` may still add sound or has state to advance: a voice
/// sounds, or the pool has a shared body, which rings on without voices.
#internal(scheduler)
pub fn[K] VoicePool::may_sound(self : VoicePool[K]) -> Bool {
  self.body is Some(_) || self.active_voice_count() > 0
}

///|
/// Whether nothing of what it played can still be heard.
#internal(scheduler)
pub fn[K] VoicePool::has_finished(self : VoicePool[K]) -> Bool {
  self.active_voice_count() == 0 &&
  self.body.map_or(true, body => body.has_finished())
}

///|
/// How many voices the pool plays at once: every handle's `slot` is below it.
pub fn[K] VoicePool::max_voices(self : VoicePool[K]) -> Int32 {
  self.slots.length()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn[K] VoicePool::last_sanitized_count(self : VoicePool[K]) -> Int32 {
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
#internal(scheduler)
pub fn sample_duck_gain(
  envelope : ArrayView[Float],
  sample_index : Int32,
  depth : Float,
) -> Float {
  (1.0 : Float) - depth * clamp_unit_float(envelope[sample_index])
}

///|
/// Mono graphs alias both inputs. Keep duck → pan → send multiplication
/// order identical on the dry bus (send_gain = 1) and both effects buses.
/// A voice with a send gain of 0 is not connected to the bus: even a sample
/// that overflows on the dry bus leaves this one alone.
fn mix_voice_into_bus(
  input : @dsp.StereoView,
  sample_count : Int32,
  bus : MutStereoView,
  left_gain : Float,
  right_gain : Float,
  send_gain : Float,
  duck_envelope : ArrayView[Float],
  duck_depth : Float,
) -> Unit {
  guard bus.length() > 0 else { return }
  let left = input.left
  let right = input.right
  let out_l = bus.left
  let out_r = bus.right
  if duck_envelope.length() > 0 && duck_depth > (0.0 : Float) {
    for i in 0..<sample_count {
      let duck = sample_duck_gain(duck_envelope, i, duck_depth)
      out_l[i] += left[i] * duck * left_gain * send_gain
      out_r[i] += right[i] * duck * right_gain * send_gain
    }
  } else {
    for i in 0..<sample_count {
      out_l[i] += left[i] * left_gain * send_gain
      out_r[i] += right[i] * right_gain * send_gain
    }
  }
}

///|
/// Render active voices into `output`, optionally accumulating post-pan
/// stereo `reverb_send` and `delay_send` buses in the same pass and applying
/// per-sample sidechain ducking from `duck_envelope`. Voices that were sent to an effect are
/// added to that, with their sends, and to nothing else.
pub fn[K] VoicePool::process(
  self : VoicePool[K],
  output~ : MutStereoView,
  reverb_send~ : MutStereoView = MutStereoView::empty(),
  delay_send~ : MutStereoView = MutStereoView::empty(),
  duck_envelope~ : ArrayView[Float] = empty_float_array[:],
) -> Unit {
  let block_size = output.length()
  if block_size <= 0 || block_size > self.context.block_size {
    self.last_sanitized_count = 0
    return
  }
  let has_reverb = reverb_send.length() > 0
  let has_delay = delay_send.length() > 0
  let has_duck = duck_envelope.length() > 0
  let mut sample_count = block_size
  if has_reverb && reverb_send.length() < sample_count {
    sample_count = reverb_send.length()
  }
  if has_delay && delay_send.length() < sample_count {
    sample_count = delay_send.length()
  }
  if has_duck && duck_envelope.length() < sample_count {
    sample_count = duck_envelope.length()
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
    let input = graph.output()
    let frame = slot.playing.frame
    let gain = Float::from_double(frame.gain)
    let gains = match graph.rendered_channels() {
      Mono => frame.pan_gains
      Stereo => frame.balance_gains
    }
    let left_gain = gain * gains.left
    let right_gain = gain * gains.right
    let duck_depth = Float::from_double(frame.duck)
    let bus = match slot.plays_into {
      None => output
      Some(effect) => effect.dry.feed()
    }
    mix_voice_into_bus(
      input, sample_count, bus, left_gain, right_gain, 1.0, duck_envelope, duck_depth,
    )
    let share = Float::from_double(frame.reverb_send)
    if share != 0.0 {
      let bus = match slot.plays_into {
        None => reverb_send
        Some(effect) => effect.reverb.feed()
      }
      mix_voice_into_bus(
        input, sample_count, bus, left_gain, right_gain, share, duck_envelope, duck_depth,
      )
    }
    let share = Float::from_double(frame.delay_send)
    if share != 0.0 {
      let bus = match slot.plays_into {
        None => delay_send
        Some(effect) => effect.delay.feed()
      }
      mix_voice_into_bus(
        input, sample_count, bus, left_gain, right_gain, share, duck_envelope, duck_depth,
      )
    }
    if self.tap is Some((slice, report)) {
      let left = slice.buffer.left
      let right = slice.buffer.right
      for i in 0..<sample_count {
        left[i] = 0.0
        right[i] = 0.0
      }
      mix_voice_into_bus(
        input,
        sample_count,
        slice.bus,
        left_gain,
        right_gain,
        1.0,
        duck_envelope,
        duck_depth,
      )
      // The pool counts and replaces these samples on its own bus.
      ignore(@dsp.sanitize_buffer(slice.bus.left))
      ignore(@dsp.sanitize_buffer(slice.bus.right))
      slice.slot = slot.index
      slice.frames = sample_count
      slice.reverb_send = frame.reverb_send
      slice.delay_send = frame.delay_send
      report(slice)
    }
    // Reclaim voices whose envelope has finished, whether in Release
    // or Active (e.g. sustain=0 decay completed). Without this check,
    // silent voices accumulate as zombies and force audible steals.
    if graph.has_finished() {
      slot.retire()
    }
  }
  sanitized += @dsp.sanitize_buffer(output.left.mut_view(end=sample_count)) +
    @dsp.sanitize_buffer(output.right.mut_view(end=sample_count))
  if has_reverb {
    sanitized += @dsp.sanitize_buffer(
        reverb_send.left.mut_view(end=sample_count),
      ) +
      @dsp.sanitize_buffer(reverb_send.right.mut_view(end=sample_count))
  }
  if has_delay {
    sanitized += @dsp.sanitize_buffer(
        delay_send.left.mut_view(end=sample_count),
      ) +
      @dsp.sanitize_buffer(delay_send.right.mut_view(end=sample_count))
  }
  if self.body is Some(body) {
    let out_l = output.left
    let out_r = output.right
    for i in 0..<sample_count {
      self.body_left.set(i, out_l[i])
      self.body_right.set(i, out_r[i])
    }
    ignore(body.feed_buffers(self.body_left, self.body_right, sample_count))
    sanitized += body.last_sanitized_count()
    let body_out = body.output()
    let bl = body_out.left
    let br = body_out.right
    for i in 0..<sample_count {
      out_l[i] = bl[i]
      out_r[i] = br[i]
    }
  }
  self.last_sanitized_count = sanitized
}

///|
/// Resolve a VoiceHandle to the slot it references, returning None if the
/// handle is out of bounds or stale (slot was stolen and reused).
fn[K] VoicePool::resolve_slot(
  self : VoicePool[K],
  handle : VoiceHandle,
) -> VoiceSlot[K]? {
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
fn[K] VoicePool::sounding_slot(
  self : VoicePool[K],
  handle : VoiceHandle,
) -> VoiceSlot[K]? {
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
fn[K] VoicePool::find_slot(self : VoicePool[K]) -> Int32 {
  for i = 0, best_releasing = -1, best_active = 0; i < self.slots.length(); {
    let slot = self.slots[i]
    match slot.state {
      VoiceState::Idle => break i
      VoiceState::Releasing => {
        let next_releasing = if best_releasing < 0 ||
          slot.allocation_order < self.slots[best_releasing].allocation_order {
          i
        } else {
          best_releasing
        }
        continue i + 1, next_releasing, best_active
      }
      VoiceState::Active => {
        let next_active = if slot.allocation_order <
          self.slots[best_active].allocation_order {
          i
        } else {
          best_active
        }
        continue i + 1, best_releasing, next_active
      }
    }
  } nobreak {
    if best_releasing >= 0 {
      best_releasing
    } else {
      best_active
    }
  }
}

///|
/// Reassign the sounding slots' allocation orders to 0, 1, 2, ... in their
/// order, and continue the pool's counter after them. Called when the
/// counter is about to overflow; keeps oldest-first stealing correct.
/// Allocates nothing.
fn[K] VoicePool::compact_allocation_orders(self : VoicePool[K]) -> Unit {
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
fn[K] VoiceSlot::begin(self : VoiceSlot[K]) -> Unit {
  let voicing = self.prepared
  self.playing = voicing
  self.addressed = voicing.graph
  self.plays_into = None
  voicing.count = 0
  voicing.lasts.fill(ControlValue::absent())
}

///|
/// Make the begun `slot` the newest sounding voice, under a new generation.
fn[K] VoicePool::activate(self : VoicePool[K], slot : VoiceSlot[K]) -> Unit {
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
/// Unboxed outcome of `VoicePool::note_on`.
/// When `Started(handle)`, `handle` identifies the started voice. Otherwise,
/// `VoicePool::last_rejection` holds the structured refusal details off the
/// audio thread.
#valtype
#derive(Debug, Eq)
pub(all) enum NoteOnResult {
  Started(VoiceHandle)
  PatchRejected
}

///|
/// Whether `note_on` started a voice.
pub fn NoteOnResult::is_started(self : NoteOnResult) -> Bool {
  self is Started(_)
}
