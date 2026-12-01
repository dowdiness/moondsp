///|
using @dsp {type AudioBuffer, type DspContext}

///|
using @graph {
  type ControlBindingBuilder,
  type ControlBindingError,
  type ControlBindingMap,
  type Dsp,
  type AnalyzedGraph,
  type GraphControl,
  type GraphControlError,
  type GraphParamSlot,
}

///|
#derive(Eq, Debug)
pub enum VoiceState {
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
const VOICE_HANDLE_PACK_FACTOR : Int64 = 2147483648L

///|
/// Generation-tagged voice handle.
/// WHY generation counter: slot indices are reused after voice stealing.
/// Without a generation tag, a stale handle from a stolen note could
/// accidentally gate_off or pan the wrong voice occupying that slot.
/// Every note_on increments the slot's generation; all operations compare
/// the handle's generation against the slot's current generation.
#derive(Eq, Debug)
#valtype
pub struct VoiceHandle {
  slot : Int32
  generation : Int32
}

///|
pub extend VoiceHandle with Eq::{not_equal, equal}

///|
pub extend VoiceHandle with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for VoiceHandle with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceHandle with Show::{to_string, output}

///|
/// Construct a handle from primitive parts for host-side fixed storage.
pub fn VoiceHandle::from_parts(
  slot~ : Int32,
  generation~ : Int32,
) -> VoiceHandle {
  { slot, generation, }
}

///|
fn VoiceHandle::pack_parts(slot~ : Int32, generation~ : Int32) -> Int64 {
  slot.to_int64() * VOICE_HANDLE_PACK_FACTOR + generation.to_int64()
}

///|
pub fn VoiceHandle::packed_slot(handle_id : Int64) -> Int32 {
  (handle_id / VOICE_HANDLE_PACK_FACTOR).to_int()
}

///|
pub fn VoiceHandle::packed_generation(handle_id : Int64) -> Int32 {
  (handle_id % VOICE_HANDLE_PACK_FACTOR).to_int()
}

///|
#derive(Eq, Debug)
pub(all) suberror BoundVoicePoolError {
  InvalidMaxVoices
  OrphanAdsr
  CompileRejected
  Binding(ControlBindingError[@control.Control])
}

///|
pub extend BoundVoicePoolError with Eq::{not_equal, equal}

///|
pub extend BoundVoicePoolError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for BoundVoicePoolError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend BoundVoicePoolError with Show::{to_string, output}

///|
/// Failure modes for VoicePool construction and template replacement.
/// Mirrors BoundVoicePoolError minus the Binding(...) variant
/// (VoicePool has no bindings).
#derive(Eq, Debug)
pub(all) suberror VoicePoolError {
  InvalidMaxVoices
  OrphanAdsr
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
/// Lift a VoicePoolError to a BoundVoicePoolError. Used by
/// BoundVoicePool's constructors after delegating to
/// validate_voice_template (which now returns VoicePoolError after
/// the boundary-type migration per ADR-0010).
pub fn BoundVoicePoolError::from_voice_pool(
  e : VoicePoolError,
) -> BoundVoicePoolError {
  match e {
    VoicePoolError::InvalidMaxVoices => BoundVoicePoolError::InvalidMaxVoices
    VoicePoolError::OrphanAdsr => BoundVoicePoolError::OrphanAdsr
    VoicePoolError::CompileRejected => BoundVoicePoolError::CompileRejected
  }
}

///|
#derive(Debug)
pub(all) enum VoiceControlError {
  InvalidVoiceHandle(VoiceHandle)
  Graph(GraphControlError)
}

///|
pub extend VoiceControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for VoiceControlError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend VoiceControlError with Show::{to_string, output}

///|
/// Why `follow` did not attach a follower.
#derive(Debug, Eq)
pub(all) enum FollowError {
  /// The handle is out of range or stale, or its voice is idle.
  InvalidVoiceHandle
  /// The follower was made for another template than the one the voice
  /// plays.
  StaleFollower
  /// The voice already follows the follower's key; its first follower stays.
  KeyAlreadyFollowed
}

///|
pub extend FollowError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend FollowError with Eq::{not_equal, equal}

///|
pub impl Show for FollowError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend FollowError with Show::{to_string, output}

///|
/// A bound voice parameter paired with the bus it reads: a function of exact
/// time `num / den` in the caller's clock. A voice that follows it reads the
/// bus while it sounds, including its release tail (ADR-0019 Decisions 1 and 9).
///
/// Resolved once against the pool's bindings, so attaching it with `follow`
/// allocates nothing. It sets every target its key binds. A follower made
/// before `set_template` no longer attaches.
pub struct VoiceFollower {
  priv key : @control.Control
  priv bindings : ReadOnlyArray[@graph.ControlBinding[@control.Control]]
  priv read : (Int64, Int64) -> @control.ControlValue
  priv template_generation : Int32
}

///|
/// The control key this follower's bus gives.
pub fn VoiceFollower::key(self : VoiceFollower) -> @control.Control {
  self.key
}

///|
/// The bus this follower reads.
pub fn VoiceFollower::read(
  self : VoiceFollower,
) -> (Int64, Int64) -> @control.ControlValue {
  self.read
}

///|
priv struct VoiceSlot {
  mut compiled : Dsp?
  /// WHY per-slot snapshot: after set_template, the pool's
  /// adsr_authoring_indices changes. note_off must iterate the SAME
  /// indices used at note_on to gate the right ADSRs. Without this,
  /// gate_off would target wrong nodes (or miss freshly-orphaned ADSRs)
  /// if the new template differs.
  mut adsr_authoring_indices_snapshot : FixedArray[Int32]
  mut state : VoiceState
  mut generation : Int32
  mut allocation_order : Int32
  mut template_generation : Int32
  /// WHY cached gains instead of a pan field: avoids 2 trig calls (cos + sin)
  /// per voice per block in process(). Updated only when pan changes
  /// (control-rate), not per block. The pan position is fully encoded by the
  /// gain pair — no separate pan field needed.
  mut pan_left_gain : Double
  mut pan_right_gain : Double
  mut send_gain : Double
  /// Voice-frame level, applied before pan and therefore before the send.
  mut gain : Double
  /// Belongs to the slot's current voice; cleared when the slot is reused.
  follows : Array[VoiceFollower]
  /// The last score-unit value applied for each of `follows`, so unchanged
  /// values apply nothing. Parallel arrays keep attaching allocation-free.
  follow_last : Array[@control.ControlValue]
  mono_buffer : AudioBuffer
}

///|
fn VoiceSlot::VoiceSlot(block_size : Int32) -> VoiceSlot {
  {
    compiled: None,
    adsr_authoring_indices_snapshot: FixedArray::make(0, 0),
    state: VoiceState::Idle,
    generation: 0,
    allocation_order: 0,
    template_generation: -1,
    // Center pan: cos(π/4) = sin(π/4) ≈ 0.7071
    pan_left_gain: @dsp.pan_left_gain(0.0),
    pan_right_gain: @dsp.pan_right_gain(0.0),
    send_gain: 0.0,
    gain: 1.0,
    follows: [],
    follow_last: [],
    mono_buffer: AudioBuffer::filled(block_size),
  }
}

///|
fn VoiceSlot::is_handle_valid(self : VoiceSlot, handle : VoiceHandle) -> Bool {
  handle.generation == self.generation
}

///|
fn VoiceSlot::update_pan(self : VoiceSlot, pan : Double) -> Unit {
  let clamped = pan.clamp(min=-1.0, max=1.0)
  self.pan_left_gain = @dsp.pan_left_gain(clamped)
  self.pan_right_gain = @dsp.pan_right_gain(clamped)
}

///|
fn VoiceSlot::update_gain(self : VoiceSlot, gain : Double) -> Unit {
  self.gain = if !@dsp.is_finite(gain) || gain < 0.0 { 0.0 } else { gain }
}

///|
fn VoiceSlot::update_send(self : VoiceSlot, gain : Double) -> Unit {
  self.send_gain = if !@dsp.is_finite(gain) {
    0.0
  } else {
    gain.clamp(min=0.0, max=1.0)
  }
}

///|
/// Gate on or off all surviving ADSR nodes using authoring indices.
/// WHY authoring indices: Dsp::gate_on/gate_off accept original
/// authoring indices and internally map through index_map (which
/// accounts for optimizer elimination + topological reordering).
/// WHY unwrap: VoicePool construction rejects orphan ADSRs (see
/// validate_voice_template) and adsr_authoring_indices is a snapshot of
/// surviving ADSR indices only. Gate operations on those indices must
/// succeed; an Err here means an invariant has been violated.
fn gate_adsrs_at_bool(
  compiled : Dsp,
  authoring_indices : FixedArray[Int32],
  gate_on : Bool,
) -> Bool {
  for n in 0..<authoring_indices.length() {
    let i = authoring_indices[n]
    let ok = if gate_on {
      compiled.gate_on_bool(i)
    } else {
      compiled.gate_off_bool(i)
    }
    if !ok {
      return false
    }
  }
  true
}

///|
fn gate_adsrs_at(
  compiled : Dsp,
  authoring_indices : FixedArray[Int32],
  gate_on : Bool,
) -> Unit {
  if !gate_adsrs_at_bool(compiled, authoring_indices, gate_on) {
    abort("voice ADSR gate invariant violated")
  }
}

///|
/// Resolve a VoiceHandle to the slot it references, returning None if the
/// handle is out of bounds or stale (slot was stolen and reused).
fn VoicePool::resolve_slot(
  self : VoicePool,
  handle : VoiceHandle,
) -> VoiceSlot? {
  if handle.slot < 0 || handle.slot >= self.max_voices {
    return None
  }
  let slot = self.slots[handle.slot]
  if !slot.is_handle_valid(handle) {
    return None
  }
  Some(slot)
}

///|
pub struct VoicePool {
  priv slots : FixedArray[VoiceSlot]
  priv mut adsr_authoring_indices : FixedArray[Int32]
  priv mut compiled_template : AnalyzedGraph
  priv mut prepared_graph : Dsp?
  priv compile_context : DspContext
  priv mut next_allocation_order : Int32
  priv mut template_generation : Int32
  priv max_voices : Int32
  priv mut last_sanitized_count : Int32
}

///|
fn prepare_voice_template(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[Dsp, VoicePoolError] {
  if compiled_template.orphan_adsr_count() > 0 {
    return Err(VoicePoolError::OrphanAdsr)
  }
  match Dsp::compile(compiled_template, context) {
    Some(graph) => Ok(graph)
    None => Err(VoicePoolError::CompileRejected)
  }
}

///|
/// Reject orphan envelopes before preparing independent runtime slots.
/// The first compiled graph becomes slot zero rather than a discarded check.
/// Each sounding voice retains its ADSR index snapshot across template changes.
pub fn VoicePool::VoicePool(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  max_voices~ : Int32 = 32,
) -> VoicePool raise VoicePoolError {
  if max_voices <= 0 {
    raise VoicePoolError::InvalidMaxVoices
  }
  let first_graph = prepare_voice_template(compiled_template, context).unwrap_or_error()
  let block_size = context.block_size()
  let slots = FixedArray::makei(max_voices, _ => VoiceSlot(block_size))
  slots[0].compiled = Some(first_graph)
  slots[0].template_generation = 0
  for i in 1..<max_voices {
    match Dsp::compile(compiled_template, context) {
      Some(compiled) => {
        slots[i].compiled = Some(compiled)
        slots[i].template_generation = 0
      }
      None => raise VoicePoolError::CompileRejected
    }
  }
  {
    slots,
    adsr_authoring_indices: compiled_template.adsr_authoring_indices(),
    compiled_template,
    prepared_graph: None,
    compile_context: context,
    next_allocation_order: 0,
    template_generation: 0,
    max_voices,
    last_sanitized_count: 0,
  }
}

///|
pub fn VoicePool::set_template(
  self : VoicePool,
  compiled_template : AnalyzedGraph,
) -> Result[Unit, VoicePoolError] {
  let prepared = match
    prepare_voice_template(compiled_template, self.compile_context) {
    Err(error) => return Err(error)
    Ok(graph) => graph
  }
  self.adopt_template(compiled_template, prepared)
  Ok(())
}

///|
fn VoicePool::adopt_template(
  self : VoicePool,
  compiled_template : AnalyzedGraph,
  prepared : Dsp,
) -> Unit {
  self.compiled_template = compiled_template
  self.prepared_graph = Some(prepared)
  self.adsr_authoring_indices = compiled_template.adsr_authoring_indices()
  self.template_generation = self.next_template_generation()
}

///|
fn VoicePool::next_template_generation(self : VoicePool) -> Int32 {
  if self.template_generation >= @int.MAX_VALUE - 1 {
    for i in 0..<self.max_voices {
      self.slots[i].template_generation = -1
    }
    0
  } else {
    self.template_generation + 1
  }
}

///|
pub struct BoundVoicePool {
  priv pool : VoicePool
  priv mut bindings : ControlBindingMap[@control.Control]
}

///|
pub fn BoundVoicePool::BoundVoicePool(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  bindings : ControlBindingBuilder[@control.Control],
  max_voices~ : Int32 = 32,
) -> BoundVoicePool raise BoundVoicePoolError {
  let pool = VoicePool(compiled_template, context, max_voices~) catch {
    error => raise BoundVoicePoolError::from_voice_pool(error)
  }
  match bindings.build(compiled_template) {
    Ok(bindings) => {
      reserve_follows(pool, bindings)
      { pool, bindings, }
    }
    Err(error) => raise BoundVoicePoolError::Binding(error)
  }
}

///|
/// A voice follows at most one bus per key, every key it follows is bound,
/// and there are no more keys than bindings, so reserving that many entries
/// keeps attaching followers from allocating on the audio thread.
fn reserve_follows(
  pool : VoicePool,
  bindings : ControlBindingMap[@control.Control],
) -> Unit {
  for slot in pool.slots {
    slot.follows.reserve_capacity(bindings.length())
    slot.follow_last.reserve_capacity(bindings.length())
  }
}

///|
pub fn BoundVoicePool::set_template(
  self : BoundVoicePool,
  compiled_template : AnalyzedGraph,
  bindings : ControlBindingBuilder[@control.Control],
) -> Result[Unit, BoundVoicePoolError] {
  let prepared = match
    prepare_voice_template(compiled_template, self.pool.compile_context) {
    Err(error) => return Err(BoundVoicePoolError::from_voice_pool(error))
    Ok(graph) => graph
  }
  let next_bindings = match bindings.build(compiled_template) {
    Ok(bindings) => bindings
    Err(error) => return Err(BoundVoicePoolError::Binding(error))
  }
  self.pool.adopt_template(compiled_template, prepared)
  reserve_follows(self.pool, next_bindings)
  self.bindings = next_bindings
  Ok(())
}

///|
/// Mark the waveforms this pool's sounding voices play in a scan of their
/// sample store (`SampleStore::begin_scan`, ADR-0026). An idle voice plays
/// nothing until it is reset for its next note, so it marks nothing.
/// Allocates nothing.
pub fn BoundVoicePool::mark_samples(self : BoundVoicePool) -> Unit {
  for slot in self.pool.slots {
    if !(slot.state is VoiceState::Idle) && slot.compiled is Some(compiled) {
      compiled.mark_samples()
    }
  }
}

///|
/// Pair the parameter bound to `key` with the bus `read`, or `None` when this
/// pool does not bind `key`.
pub fn BoundVoicePool::follower(
  self : BoundVoicePool,
  key : @control.Control,
  read : (Int64, Int64) -> @control.ControlValue,
) -> VoiceFollower? {
  guard self.bindings.bindings(key) is Some(bindings) else { return None }
  Some({
    key,
    bindings,
    read,
    template_generation: self.pool.template_generation,
  })
}

///|
/// The `index`-th follower the voice behind `handle` follows, in the order it
/// started following them, while it sounds, release included; `None` past the
/// last, once the voice is idle, or for a stale handle. Allocates nothing.
pub fn BoundVoicePool::followed(
  self : BoundVoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> VoiceFollower? {
  guard handle.slot >= 0 && handle.slot < self.pool.slots.length() else {
    return None
  }
  let slot = self.pool.slots[handle.slot]
  guard slot.is_handle_valid(handle) && !(slot.state is VoiceState::Idle) else {
    return None
  }
  slot.follows.get(index)
}

///|
/// Make the voice behind `handle` follow `follower` from the next
/// `update_follows`; `None` when it does, otherwise why not. A voice follows
/// each key once: a second follower for a key it follows is refused and the
/// first stays. Allocates nothing, so a host may call it on the audio thread.
///
/// WHY an Option, not a Result: `Ok(())` is a new object on native and
/// wasm-gc, while `None` and a field-less `FollowError` are immediates on
/// both.
pub fn BoundVoicePool::follow(
  self : BoundVoicePool,
  handle : VoiceHandle,
  follower : VoiceFollower,
) -> FollowError? {
  guard handle.slot >= 0 && handle.slot < self.pool.slots.length() else {
    return Some(InvalidVoiceHandle)
  }
  let slot = self.pool.slots[handle.slot]
  guard slot.is_handle_valid(handle) && !(slot.state is VoiceState::Idle) else {
    return Some(InvalidVoiceHandle)
  }
  guard slot.template_generation == follower.template_generation else {
    return Some(StaleFollower)
  }
  guard !slot.follows_key(follower.key) else { return Some(KeyAlreadyFollowed) }
  slot.follows.push(follower)
  slot.follow_last.push(@control.ControlValue::absent())
  None
}

///|
fn VoiceSlot::follows_key(self : VoiceSlot, key : @control.Control) -> Bool {
  for follower in self.follows {
    if follower.key == key {
      return true
    }
  }
  false
}

///|
/// Start a voice from a note's controls: graph-bound keys convert through
/// their bindings' units, and voice-frame keys set the new voice's frame. Keys
/// this pool does not bind are ignored.
///
/// Each key whose value varies keeps following it while the voice sounds,
/// unless the key is fixed at onset (`Control::follows`); `update_follows`
/// applies it.
pub fn[C : @control.ControlSource] BoundVoicePool::note_on(
  self : BoundVoicePool,
  controls : C,
) -> VoiceHandle? {
  let value_of = key => controls.value(key).get()
  let resolved = match self.note_gate(controls) {
    InvalidDuration => return None
    EventEnd => self.bindings.resolve_controls(value_of)
    // A held note sustains at full level until its gate ends.
    AfterSeconds(_) =>
      self.bindings.resolve_controls(key => {
        match key {
          Decay => Some(0.0)
          Sustain => Some(1.0)
          _ => value_of(key)
        }
      })
  }
  let handle = self.pool.note_on(resolved)
  if handle is Some(handle) {
    self.bindings.each_voice_value(value_of, (param, value) => {
      match param {
        @graph.VoiceParam::Gain =>
          ignore(self.pool.set_voice_gain_result(handle, value))
        @graph.VoiceParam::Pan =>
          ignore(self.pool.set_voice_pan_result(handle, value))
        @graph.VoiceParam::Send =>
          ignore(self.pool.set_voice_send_result(handle, value))
      }
    })
    let slot = self.pool.slots[handle.slot]
    let keys = self.bindings.keys()
    for index in 0..<keys.length() {
      let key = keys[index]
      // A control fixed at onset gets no follower, so it costs nothing per
      // block (ADR-0026 Decision 4).
      guard key.follows() && controls.reader(key) is Some(read) else {
        continue
      }
      guard self.follower(key, read) is Some(follower) else { continue }
      slot.follows.push(follower)
      // The voice already holds its onset value, so only a change applies.
      slot.follow_last.push(controls.value(key))
    }
  }
  handle
}

///|
/// Apply each sounding voice's followed values at exact time `num / den`
/// (`den > 0`), only where they changed. Allocates nothing.
pub fn BoundVoicePool::update_follows(
  self : BoundVoicePool,
  num : Int64,
  den : Int64,
) -> Unit {
  for slot in self.pool.slots {
    guard !(slot.state is VoiceState::Idle) else { continue }
    for index, follower in slot.follows {
      let read = (follower.read)(num, den)
      guard !read.is_absent() && read != slot.follow_last[index] else {
        continue
      }
      slot.follow_last[index] = read
      // Present by the guard. `get` would box an `Option` per read on wasm-gc
      // (it is not inlined there), so the audio thread reads with `unwrap_or`.
      let value = read.unwrap_or(0.0)
      for target in 0..<follower.bindings.length() {
        let binding = follower.bindings[target]
        match binding.target {
          Voice(Gain) => slot.update_gain(value)
          Voice(Pan) => slot.update_pan(value)
          Voice(Send) => slot.update_send(value)
          Graph(node~, slot=param, unit~, scale~) =>
            match slot.compiled {
              Some(compiled) => {
                let converted = unit.convert(value) * scale
                if compiled.can_set_param_bool(node, param, converted) {
                  ignore(compiled.set_param_bool(node, param, converted))
                }
              }
              None => ()
            }
        }
      }
    }
  }
}

///|
/// Trigger a voice with an already-materialized graph-control batch.
/// This bypasses string-key control-map resolution while preserving the same
/// transactional semantics as `VoicePool::note_on`.
pub fn BoundVoicePool::note_on_graph_controls(
  self : BoundVoicePool,
  controls : Array[GraphControl],
) -> VoiceHandle? {
  self.pool.note_on(controls)
}

///|
/// Trigger a voice from four fixed, prevalidated parameter updates and set its
/// pan before it becomes visible to callers. This is for host integrations that
/// validate a stable template outside the audio callback and need a non-allocating
/// note-on path. Returns a negative id on rejection; dynamic graph-control callers
/// should use `note_on_graph_controls`.
pub fn BoundVoicePool::note_on_prevalidated_params4_id(
  self : BoundVoicePool,
  node0 : Int32,
  slot0 : GraphParamSlot,
  value0 : Double,
  node1 : Int32,
  slot1 : GraphParamSlot,
  value1 : Double,
  node2 : Int32,
  slot2 : GraphParamSlot,
  value2 : Double,
  node3 : Int32,
  slot3 : GraphParamSlot,
  value3 : Double,
  pan : Double,
) -> Int64 {
  self.pool.note_on_prevalidated_params4_id(
    node0, slot0, value0, node1, slot1, value1, node2, slot2, value2, node3, slot3,
    value3, pan,
  )
}

///|
/// Allocation-conscious note-off predicate for host callback paths.
pub fn BoundVoicePool::note_off_bool(
  self : BoundVoicePool,
  handle : VoiceHandle,
) -> Bool {
  self.pool.note_off_bool(handle)
}

///|
pub fn BoundVoicePool::note_off_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
) -> Result[Unit, VoiceControlError] {
  self.pool.note_off_result(handle)
}

///|
pub fn BoundVoicePool::kill_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
) -> Result[Unit, VoiceControlError] {
  self.pool.kill_result(handle)
}

///|
pub fn BoundVoicePool::note_off_all(self : BoundVoicePool) -> Unit {
  self.pool.note_off_all()
}

///|
pub fn BoundVoicePool::kill_all(self : BoundVoicePool) -> Unit {
  self.pool.kill_all()
}

///|
/// Allocation-conscious pan update predicate for host callback paths.
pub fn BoundVoicePool::set_voice_pan_bool(
  self : BoundVoicePool,
  handle : VoiceHandle,
  pan : Double,
) -> Bool {
  self.pool.set_voice_pan_bool(handle, pan)
}

///|
pub fn BoundVoicePool::set_voice_pan_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
  pan : Double,
) -> Result[Unit, VoiceControlError] {
  self.pool.set_voice_pan_result(handle, pan)
}

///|
/// Set this voice's level. It scales the voice before pan, so the send follows.
pub fn BoundVoicePool::set_voice_gain_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> Result[Unit, VoiceControlError] {
  self.pool.set_voice_gain_result(handle, gain)
}

///|
/// Set this voice's gain into the pool's single stereo send output.
pub fn BoundVoicePool::set_voice_send_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> Result[Unit, VoiceControlError] {
  self.pool.set_voice_send_result(handle, gain)
}

///|
/// Apply a batch atomically to all selected live voices, in selection order.
/// Voices may belong to different pools; each is validated against its own
/// graph before any voice changes.
pub fn apply_controls_to_voices(
  voices : Array[(BoundVoicePool, VoiceHandle)],
  controls : Array[GraphControl],
) -> Result[Unit, VoiceControlError] {
  // Retain handle failures in place: an earlier graph rejection must win over
  // a later stale handle. No voice is changed until every target is prepared.
  let targets = voices.map(voice => voice.0.pool.compiled_voice_result(voice.1))
  Dsp::apply_controls_to_all(targets, controls, error => {
    VoiceControlError::Graph(error)
  })
}

///|
/// Apply one validated graph control to an already-sounding voice.
pub fn BoundVoicePool::apply_voice_control_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
  control : GraphControl,
) -> Result[Unit, VoiceControlError] {
  self.pool.apply_voice_controls_result(handle, [control])
}

///|
/// Allocation-conscious live parameter update predicate for host callback paths.
pub fn BoundVoicePool::apply_voice_param_bool(
  self : BoundVoicePool,
  handle : VoiceHandle,
  node_index : Int32,
  slot : GraphParamSlot,
  value : Double,
) -> Bool {
  self.pool.apply_voice_param_bool(handle, node_index, slot, value)
}

///|
/// Apply a graph-control batch transactionally to an already-sounding voice.
pub fn BoundVoicePool::apply_voice_controls_result(
  self : BoundVoicePool,
  handle : VoiceHandle,
  controls : Array[GraphControl],
) -> Result[Unit, VoiceControlError] {
  self.pool.apply_voice_controls_result(handle, controls)
}

///|
/// Each target this pool's template binds `key` to, in binding order;
/// `None` when the template does not bind `key`.
pub fn BoundVoicePool::bindings(
  self : BoundVoicePool,
  key : @control.Control,
) -> ReadOnlyArray[@graph.ControlBinding[@control.Control]]? {
  self.bindings.bindings(key)
}

///|
pub fn BoundVoicePool::voice_state(
  self : BoundVoicePool,
  handle : VoiceHandle,
) -> VoiceState {
  self.pool.voice_state(handle)
}

///|
pub fn BoundVoicePool::active_voice_count(self : BoundVoicePool) -> Int32 {
  self.pool.active_voice_count()
}

///|
/// How many voices the pool plays at once: every handle's `slot` is below it.
pub fn BoundVoicePool::max_voices(self : BoundVoicePool) -> Int32 {
  self.pool.max_voices
}

///|
pub fn BoundVoicePool::last_sanitized_count(self : BoundVoicePool) -> Int32 {
  self.pool.last_sanitized_count()
}

///|
pub fn BoundVoicePool::process(
  self : BoundVoicePool,
  context : DspContext,
  left : AudioBuffer,
  right : AudioBuffer,
) -> Unit {
  self.pool.process(context, left, right)
}

///|
/// Render dry stereo and the pool's single post-pan stereo send in one pass.
pub fn BoundVoicePool::process_with_send(
  self : BoundVoicePool,
  context : DspContext,
  left : AudioBuffer,
  right : AudioBuffer,
  send_left : AudioBuffer,
  send_right : AudioBuffer,
) -> Unit {
  self.pool.process_with_send(context, left, right, send_left, send_right)
}

///|
pub fn VoicePool::active_voice_count(self : VoicePool) -> Int32 {
  let count = for i in 0..<self.max_voices; total = 0 {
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
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call, across both L and R output channels after mixdown.
pub fn VoicePool::last_sanitized_count(self : VoicePool) -> Int32 {
  self.last_sanitized_count
}

///|
/// WHY three-tier priority: Idle slots are free — no audible cost.
/// Releasing voices are already fading out, so stealing them causes minimal
/// pop. Active voices are a last resort — cutting them is audible but
/// unavoidable at full polyphony. Within each tier, oldest-first ensures
/// the most recently played notes survive longest.
fn VoicePool::find_slot(self : VoicePool) -> Int32 {
  // Priority 1: any idle slot (free)
  for i = 0; i < self.max_voices; i = i + 1 {
    if self.slots[i].state is VoiceState::Idle {
      return i
    }
  }
  // Priority 2: oldest releasing voice (least audible pop)
  let mut best_releasing = -1
  let mut best_releasing_order = @int.MAX_VALUE
  for i = 0; i < self.max_voices; i = i + 1 {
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
  for i = 0; i < self.max_voices; i = i + 1 {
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
    for i in 0..<self.max_voices if !(self.slots[i].state is VoiceState::Idle) => {
      (i, self.slots[i].allocation_order)
    }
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
fn VoicePool::activate_slot(
  self : VoicePool,
  slot : VoiceSlot,
  slot_index : Int32,
  compiled : Dsp,
  pan : Double,
) -> Int64 {
  gate_adsrs_at(compiled, self.adsr_authoring_indices, true)
  slot.compiled = Some(compiled)
  slot.template_generation = self.template_generation
  // WHY direct snapshot reference: `set_template` replaces the pool snapshot
  // instead of mutating it. Holding the current FixedArray preserves the note-on
  // ADSR set for later note_off without allocating a per-note copy.
  slot.adsr_authoring_indices_snapshot = self.adsr_authoring_indices
  // Every note starts from its own voice frame: pan from the caller (center
  // unless given), no send, unit gain. Nothing carries over from the slot's
  // previous note.
  slot.update_pan(pan)
  slot.send_gain = 0.0
  slot.gain = 1.0
  slot.follows.clear()
  slot.follow_last.clear()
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
  VoiceHandle::pack_parts(slot=slot_index, generation=slot.generation)
}

///|
fn VoicePool::note_on_prevalidated_params4_id(
  self : VoicePool,
  node0 : Int32,
  slot0 : GraphParamSlot,
  value0 : Double,
  node1 : Int32,
  slot1 : GraphParamSlot,
  value1 : Double,
  node2 : Int32,
  slot2 : GraphParamSlot,
  value2 : Double,
  node3 : Int32,
  slot3 : GraphParamSlot,
  value3 : Double,
  pan : Double,
) -> Int64 {
  let slot_index = self.find_slot()
  let slot = self.slots[slot_index]
  let compiled = match slot.compiled {
    Some(existing) if slot.template_generation == self.template_generation =>
      existing
    _ => return -1L
  }
  if !compiled.can_set_param_bool(node0, slot0, value0) ||
    !compiled.can_set_param_bool(node1, slot1, value1) ||
    !compiled.can_set_param_bool(node2, slot2, value2) ||
    !compiled.can_set_param_bool(node3, slot3, value3) {
    return -1L
  }
  compiled.reset_runtime_state()
  if !compiled.set_param_bool(node0, slot0, value0) ||
    !compiled.set_param_bool(node1, slot1, value1) ||
    !compiled.set_param_bool(node2, slot2, value2) ||
    !compiled.set_param_bool(node3, slot3, value3) {
    return -1L
  }
  self.activate_slot(slot, slot_index, compiled, pan)
}

///|
pub fn VoicePool::note_on(
  self : VoicePool,
  params : Array[GraphControl],
) -> VoiceHandle? {
  let slot_index = self.find_slot()
  let slot = self.slots[slot_index]
  // WHY fresh compile on active-slot params: keep the old active slot untouched
  // if a stealing note's params reject. Idle slots can reset/reuse their
  // prepared graph because no old voice can be damaged by a rejected note-on.
  let force_fresh = !(slot.state is VoiceState::Idle) && !params.is_empty()
  let mut reused_prepared = false
  let mut used_template_preparation = false
  let compiled = match slot.compiled {
    Some(existing) if !force_fresh &&
      slot.template_generation == self.template_generation => {
      reused_prepared = true
      existing
    }
    _ =>
      match self.prepared_graph {
        Some(prepared) => {
          used_template_preparation = true
          prepared
        }
        None =>
          match Dsp::compile(self.compiled_template, self.compile_context) {
            Some(c) => c
            None => return None
          }
      }
  }
  if reused_prepared {
    compiled.reset_runtime_state()
  }
  // WHY transactional: if any param is invalid, the voice is not activated.
  // This prevents partially-configured voices with default/stale settings.
  if !params.is_empty() {
    if compiled.apply_controls(params) is Err(_) {
      return None
    }
  }
  if used_template_preparation {
    self.prepared_graph = None
  }
  let handle_id = self.activate_slot(slot, slot_index, compiled, 0.0)
  Some(
    VoiceHandle::from_parts(
      slot=VoiceHandle::packed_slot(handle_id),
      generation=VoiceHandle::packed_generation(handle_id),
    ),
  )
}

///|
/// Allocation-conscious note-off predicate for host callback paths.
fn VoicePool::note_off_bool(self : VoicePool, handle : VoiceHandle) -> Bool {
  match self.resolve_slot(handle) {
    None => false
    Some(slot) => {
      if slot.state is VoiceState::Idle {
        return false
      }
      match slot.compiled {
        Some(compiled) =>
          if gate_adsrs_at_bool(
              compiled,
              slot.adsr_authoring_indices_snapshot,
              false,
            ) {
            slot.state = VoiceState::Releasing
            true
          } else {
            false
          }
        None => false
      }
    }
  }
}

///|
pub fn VoicePool::note_off_result(
  self : VoicePool,
  handle : VoiceHandle,
) -> Result[Unit, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) => {
      if slot.state is VoiceState::Idle {
        return Err(VoiceControlError::InvalidVoiceHandle(handle))
      }
      match slot.compiled {
        // WHY adsr_authoring_indices_snapshot: uses the indices from
        // note_on time, not the current self.adsr_authoring_indices which
        // may have changed via set_template.
        Some(compiled) =>
          gate_adsrs_at(compiled, slot.adsr_authoring_indices_snapshot, false)
        None => return Err(VoiceControlError::InvalidVoiceHandle(handle))
      }
      slot.state = VoiceState::Releasing
      Ok(())
    }
  }
}

///|
fn VoicePool::kill_result(
  self : VoicePool,
  handle : VoiceHandle,
) -> Result[Unit, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) => {
      if slot.state is VoiceState::Idle {
        return Err(VoiceControlError::InvalidVoiceHandle(handle))
      }
      match slot.compiled {
        Some(compiled) => compiled.reset_runtime_state()
        None => ()
      }
      slot.state = VoiceState::Idle
      Ok(())
    }
  }
}

///|
pub fn VoicePool::note_off_all(self : VoicePool) -> Unit {
  for i = 0; i < self.max_voices; i = i + 1 {
    let slot = self.slots[i]
    if slot.state is VoiceState::Active {
      match slot.compiled {
        Some(compiled) =>
          gate_adsrs_at(compiled, slot.adsr_authoring_indices_snapshot, false)
        None => ()
      }
      slot.state = VoiceState::Releasing
    }
  }
}

///|
pub fn VoicePool::kill_all(self : VoicePool) -> Unit {
  for i = 0; i < self.max_voices; i = i + 1 {
    let slot = self.slots[i]
    if slot.state is VoiceState::Idle {
      continue i + 1
    }
    match slot.compiled {
      Some(compiled) => compiled.reset_runtime_state()
      None => ()
    }
    slot.state = VoiceState::Idle
  }
}

///|
/// Allocation-conscious pan update predicate for host callback paths.
fn VoicePool::set_voice_pan_bool(
  self : VoicePool,
  handle : VoiceHandle,
  pan : Double,
) -> Bool {
  match self.resolve_slot(handle) {
    None => false
    Some(slot) => {
      slot.update_pan(pan)
      true
    }
  }
}

///|
pub fn VoicePool::set_voice_pan_result(
  self : VoicePool,
  handle : VoiceHandle,
  pan : Double,
) -> Result[Unit, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) => {
      slot.update_pan(pan)
      Ok(())
    }
  }
}

///|
/// Set this voice's level. It scales the voice before pan, so the send follows.
pub fn VoicePool::set_voice_gain_result(
  self : VoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> Result[Unit, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) => {
      slot.update_gain(gain)
      Ok(())
    }
  }
}

///|
pub fn VoicePool::set_voice_send_result(
  self : VoicePool,
  handle : VoiceHandle,
  gain : Double,
) -> Result[Unit, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) => {
      slot.update_send(gain)
      Ok(())
    }
  }
}

///|
fn VoicePool::compiled_voice_result(
  self : VoicePool,
  handle : VoiceHandle,
) -> Result[Dsp, VoiceControlError] {
  match self.resolve_slot(handle) {
    None => Err(VoiceControlError::InvalidVoiceHandle(handle))
    Some(slot) =>
      if slot.state is VoiceState::Idle {
        Err(VoiceControlError::InvalidVoiceHandle(handle))
      } else {
        match slot.compiled {
          Some(compiled) => Ok(compiled)
          None => Err(VoiceControlError::InvalidVoiceHandle(handle))
        }
      }
  }
}

///|
fn VoicePool::apply_voice_controls_result(
  self : VoicePool,
  handle : VoiceHandle,
  controls : Array[GraphControl],
) -> Result[Unit, VoiceControlError] {
  let compiled = match self.compiled_voice_result(handle) {
    Ok(compiled) => compiled
    Err(error) => return Err(error)
  }
  match compiled.apply_controls(controls) {
    Ok(_) => Ok(())
    Err(error) => Err(VoiceControlError::Graph(error))
  }
}

///|
fn VoicePool::apply_voice_param_bool(
  self : VoicePool,
  handle : VoiceHandle,
  node_index : Int32,
  slot : GraphParamSlot,
  value : Double,
) -> Bool {
  match self.resolve_slot(handle) {
    None => false
    Some(slot_state) =>
      if slot_state.state is VoiceState::Idle {
        false
      } else {
        match slot_state.compiled {
          Some(compiled) =>
            compiled.can_set_param_bool(node_index, slot, value) &&
            compiled.set_param_bool(node_index, slot, value)
          None => false
        }
      }
  }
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
  for i = 0; i < self.max_voices; i = i + 1 {
    let slot = self.slots[i]
    if slot.state is VoiceState::Idle {
      continue i + 1
    }
    match slot.compiled {
      None => {
        slot.state = VoiceState::Idle
        continue i + 1
      }
      Some(compiled) => {
        compiled.process(context, slot.mono_buffer)
        // WHY cached gains: pan_left_gain/pan_right_gain are updated only
        // when set_voice_pan is called (control-rate), not here (audio-rate).
        // This avoids 2 trig calls per voice per block.
        // Mix order: gain -> pan -> (dry, send).
        let left_gain = slot.gain * slot.pan_left_gain
        let right_gain = slot.gain * slot.pan_right_gain
        if write_send {
          let send_gain = slot.send_gain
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
        if compiled.is_voice_finished() {
          slot.state = VoiceState::Idle
        }
      }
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
pub fn VoicePool::process(
  self : VoicePool,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.process_outputs(
    context, left_output, right_output, left_output, right_output, false,
  )
}

///|
/// Render dry stereo and the pool's single post-pan stereo send in one pass.
pub fn VoicePool::process_with_send(
  self : VoicePool,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  send_left : AudioBuffer,
  send_right : AudioBuffer,
) -> Unit {
  self.process_outputs(
    context, left_output, right_output, send_left, send_right, true,
  )
}

///|
/// Gate timing selected by the instrument. Release continues after gate-off.
#derive(Debug, Eq)
pub(all) enum NoteGate {
  EventEnd
  AfterSeconds(GateSeconds)
  InvalidDuration
}

///|
/// A held note's gate length: `attack + hold`, both in their control's domain,
/// so at most `2 × MAX_SECONDS`. Only `note_gate` makes one.
#derive(Debug, Eq)
pub struct GateSeconds {
  priv seconds : Double
}

///|
pub fn GateSeconds::seconds(self : GateSeconds) -> Double {
  self.seconds
}

///|
pub extend NoteGate with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NoteGate with Eq::{not_equal, equal}

///|
/// Resolve gate timing without starting a voice or changing the input controls.
/// Controls are in score units: attack and hold in seconds.
/// Instruments without all four envelope bindings retain their event gate.
pub fn[C : @control.ControlSource] BoundVoicePool::note_gate(
  self : BoundVoicePool,
  controls : C,
) -> NoteGate {
  let hold = match controls.value(Hold).get() {
    Some(seconds) => seconds
    None => return EventEnd
  }
  let default_attack = match self.bindings.default_value(Attack) {
    Some(attack) if self.bindings.default_value(Decay) is Some(_) &&
      self.bindings.default_value(Sustain) is Some(_) &&
      self.bindings.default_value(Release) is Some(_) => attack
    _ => return EventEnd
  }
  let attack = controls.value(Attack).get().unwrap_or(default_attack)
  guard @control.Control::Hold.admits(hold) &&
    @control.Control::Attack.admits(attack) else {
    InvalidDuration
  }
  AfterSeconds({ seconds: attack + hold, })
}
