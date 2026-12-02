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
/// allocates nothing.
pub struct VoiceFollower {
  priv key : @control.Control
  priv targets : ReadOnlyArray[@graph.BoundTarget]
  priv read : (Int64, Int64) -> @control.ControlValue
  priv template_generation : Int32
}

///|
priv struct VoiceSlot {
  /// Its position in the pool, which handles carry.
  index : Int32
  mut compiled : Dsp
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
  mut follows : FixedArray[Following]
  mut follow_count : Int32
  mono_buffer : AudioBuffer
}

///|
fn VoiceSlot::VoiceSlot(
  index : Int32,
  block_size : Int32,
  compiled : Dsp,
) -> VoiceSlot {
  {
    index,
    compiled,
    adsr_authoring_indices_snapshot: FixedArray::make(0, 0),
    state: VoiceState::Idle,
    generation: 0,
    allocation_order: 0,
    template_generation: 0,
    // Center pan: cos(π/4) = sin(π/4) ≈ 0.7071
    pan_left_gain: @dsp.pan_left_gain(0.0),
    pan_right_gain: @dsp.pan_right_gain(0.0),
    send_gain: 0.0,
    gain: 1.0,
    follows: [],
    follow_count: 0,
    mono_buffer: AudioBuffer::filled(block_size),
  }
}

///|
/// A bus a voice follows, with the last value applied from it.
priv struct Following {
  mut key : @control.Control
  mut targets : ReadOnlyArray[@graph.BoundTarget]
  mut read : (Int64, Int64) -> @control.ControlValue
  mut last : @control.ControlValue
}

///|
fn nothing_to_read(_ : Int64, _ : Int64) -> @control.ControlValue {
  @control.ControlValue::absent()
}

///|
fn VoiceSlot::start_following(
  self : VoiceSlot,
  key : @control.Control,
  targets : ReadOnlyArray[@graph.BoundTarget],
  read : (Int64, Int64) -> @control.ControlValue,
  last : @control.ControlValue,
) -> Unit {
  let following = self.follows[self.follow_count]
  following.key = key
  following.targets = targets
  following.read = read
  following.last = last
  self.follow_count += 1
}

///|
fn VoiceSlot::is_handle_valid(self : VoiceSlot, handle : VoiceHandle) -> Bool {
  handle.generation == self.generation
}

///|
/// Set a voice-frame parameter to the value of its range nearest `value`.
fn VoiceSlot::set_frame(
  self : VoiceSlot,
  param : @graph.VoiceParam,
  value : Double,
) -> Unit {
  let value = param.project(value)
  match param {
    Gain => self.gain = value
    Pan => {
      self.pan_left_gain = @dsp.pan_left_gain(value)
      self.pan_right_gain = @dsp.pan_right_gain(value)
    }
    Send => self.send_gain = value
  }
}

///|
/// Set `target` from a score value. Total: the target belongs to the
/// template this voice plays. Allocates nothing.
fn VoiceSlot::write(
  self : VoiceSlot,
  target : @graph.BoundTarget,
  value : Double,
) -> Unit {
  match target {
    Voice(param) => self.set_frame(param, value)
    Graph(param, unit~, scale~) =>
      self.compiled.write(param, unit.convert(value) * scale)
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
  let slots = FixedArray::makei(max_voices, i => {
    let compiled = if i == 0 {
      first_graph
    } else {
      match Dsp::compile(compiled_template, context) {
        Some(compiled) => compiled
        None => raise VoicePoolError::CompileRejected
      }
    }
    VoiceSlot(i, block_size, compiled)
  })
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
  /// The attack a held note's gate adds to its hold, when this pool binds all
  /// four envelope keys; absent otherwise.
  priv mut gate_attack : @control.ControlValue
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
      { pool, bindings, gate_attack: gate_attack(bindings), }
    }
    Err(error) => raise BoundVoicePoolError::Binding(error)
  }
}

///|
fn gate_attack(
  bindings : ControlBindingMap[@control.Control],
) -> @control.ControlValue {
  match bindings.default_value(Attack) {
    Some(attack) if bindings.default_value(Decay) is Some(_) &&
      bindings.default_value(Sustain) is Some(_) &&
      bindings.default_value(Release) is Some(_) =>
      @control.ControlValue::of(attack)
    _ => @control.ControlValue::absent()
  }
}

///|
/// A voice follows each key at most once, and only keys this pool binds.
fn reserve_follows(
  pool : VoicePool,
  bindings : ControlBindingMap[@control.Control],
) -> Unit {
  let needed = bindings.keys().length()
  for slot in pool.slots {
    let have = slot.follows.length()
    if have < needed {
      slot.follows = FixedArray::makei(needed, i => {
        if i < have {
          slot.follows[i]
        } else {
          {
            key: Gain,
            targets: [],
            read: nothing_to_read,
            last: @control.ControlValue::absent(),
          }
        }
      })
    }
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
  self.gate_attack = gate_attack(next_bindings)
  Ok(())
}

///|
/// Mark the waveforms this pool's sounding voices play in a scan of their
/// sample store (`SampleStore::begin_scan`, ADR-0026). An idle voice plays
/// nothing until it is reset for its next note, so it marks nothing.
/// Allocates nothing.
pub fn BoundVoicePool::mark_samples(self : BoundVoicePool) -> Unit {
  for slot in self.pool.slots {
    if !(slot.state is VoiceState::Idle) {
      slot.compiled.mark_samples()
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
  guard self.bindings.bindings(key) is Some(targets) else { return None }
  Some({
    key,
    targets,
    read,
    template_generation: self.pool.template_generation,
  })
}

///|
/// The key of the `index`-th bus the voice behind `handle` follows, in the
/// order it started following them, while it sounds, release included;
/// `None` past the last, once the voice is idle, or for a stale handle.
pub fn BoundVoicePool::followed_key(
  self : BoundVoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> @control.Control? {
  match self.following(handle, index) {
    Some(following) => Some(following.key)
    None => None
  }
}

///|
/// The reader of the `index`-th bus the voice behind `handle` follows, as
/// `followed_key` orders them.
pub fn BoundVoicePool::followed_reader(
  self : BoundVoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> ((Int64, Int64) -> @control.ControlValue)? {
  match self.following(handle, index) {
    Some(following) => Some(following.read)
    None => None
  }
}

///|
fn BoundVoicePool::following(
  self : BoundVoicePool,
  handle : VoiceHandle,
  index : Int32,
) -> Following? {
  guard handle.slot >= 0 && handle.slot < self.pool.slots.length() else {
    return None
  }
  let slot = self.pool.slots[handle.slot]
  guard slot.is_handle_valid(handle) &&
    !(slot.state is VoiceState::Idle) &&
    index >= 0 &&
    index < slot.follow_count else {
    return None
  }
  Some(slot.follows[index])
}

///|
/// Make the voice behind `handle` follow `follower` from the next
/// `update_follows`; `None` when it does, otherwise why not. A voice follows
/// each key once: a second follower for a key it follows is refused and the
/// first stays.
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
  slot.start_following(
    follower.key,
    follower.targets,
    follower.read,
    @control.ControlValue::absent(),
  )
  None
}

///|
fn VoiceSlot::follows_key(self : VoiceSlot, key : @control.Control) -> Bool {
  for index in 0..<self.follow_count {
    if self.follows[index].key == key {
      return true
    }
  }
  false
}

///|
/// Start a voice from a note's controls: each bound key's onset value sets
/// its targets, in binding order, converted through their units and taken to
/// the nearest value each parameter accepts. Keys this pool does not bind are
/// ignored.
///
/// Each key whose value varies keeps following it while the voice sounds,
/// unless the key is fixed at onset (`Control::follows`); `update_follows`
/// applies it.
pub fn[C : @control.ControlSource] BoundVoicePool::note_on(
  self : BoundVoicePool,
  controls : C,
) -> VoiceHandle? {
  let held = self.holds(controls)
  guard self.pool.claim(pan=0.0) is Some(slot) else { return None }
  let bindings = self.bindings.in_order()
  for index in 0..<bindings.length() {
    let (key, target) = bindings[index]
    let value = match key {
      Decay if held => @control.ControlValue::of(0.0)
      Sustain if held => @control.ControlValue::of(1.0)
      _ => controls.value(key)
    }
    if !value.is_absent() {
      slot.write(target, value.unwrap_or(0.0))
    }
  }
  let keys = self.bindings.keys()
  for index in 0..<keys.length() {
    let key = keys[index]
    guard key.follows() && controls.reader(key) is Some(read) else { continue }
    guard self.bindings.bindings(key) is Some(targets) else { continue }
    slot.start_following(key, targets, read, controls.value(key))
  }
  Some(self.pool.activate(slot))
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
    for index in 0..<slot.follow_count {
      let following = slot.follows[index]
      let read = (following.read)(num, den)
      guard !read.is_absent() && read != following.last else { continue }
      following.last = read
      let value = read.unwrap_or(0.0)
      for target in 0..<following.targets.length() {
        slot.write(following.targets[target], value)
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
/// A parameter of the template this pool plays, resolved once for a host that
/// starts notes from fixed parameters. `set_template` makes it stale.
#derive(Debug, Eq)
pub struct VoiceParamTarget {
  priv target : @graph.ParamTarget
  priv template_generation : Int32
}

///|
pub extend VoiceParamTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceParamTarget with Eq::{not_equal, equal}

///|
/// The parameter `slot` of authoring node `node` in this pool's template;
/// `None` when the node is out of range or eliminated, or the slot is not
/// settable.
pub fn BoundVoicePool::param_target(
  self : BoundVoicePool,
  node : Int32,
  slot : GraphParamSlot,
) -> VoiceParamTarget? {
  self.pool.compiled_template
  .param_target(node, slot)
  .map(target => { target, template_generation: self.pool.template_generation, })
}

///|
/// Start a voice from four parameter values, each taken to the nearest value
/// its parameter accepts, and a pan, before the voice becomes visible to
/// callers. Returns the packed handle id, or a negative id when a target is
/// stale or no graph can be prepared. Allocates nothing once the pool's
/// voices are prepared, so a host may call it on the audio thread.
pub fn BoundVoicePool::note_on_params4_id(
  self : BoundVoicePool,
  target0 : VoiceParamTarget,
  value0 : Double,
  target1 : VoiceParamTarget,
  value1 : Double,
  target2 : VoiceParamTarget,
  value2 : Double,
  target3 : VoiceParamTarget,
  value3 : Double,
  pan : Double,
) -> Int64 {
  let generation = self.pool.template_generation
  guard target0.template_generation == generation &&
    target1.template_generation == generation &&
    target2.template_generation == generation &&
    target3.template_generation == generation else {
    return -1L
  }
  guard self.pool.claim(pan~) is Some(slot) else { return -1L }
  slot.compiled.write(target0.target, value0)
  slot.compiled.write(target1.target, value1)
  slot.compiled.write(target2.target, value2)
  slot.compiled.write(target3.target, value3)
  self.pool.activate_id(slot)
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
) -> ReadOnlyArray[@graph.BoundTarget]? {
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
/// The graph a new note on `slot` plays: its own when it plays the current
/// template, else the template's prepared graph, else a fresh compile. `None`
/// only when compiling fails. Changes nothing.
fn VoicePool::graph_for(self : VoicePool, slot : VoiceSlot) -> Dsp? {
  if slot.template_generation == self.template_generation {
    Some(slot.compiled)
  } else if self.prepared_graph is Some(prepared) {
    Some(prepared)
  } else {
    Dsp::compile(self.compiled_template, self.compile_context)
  }
}

///|
/// Give `slot` the graph and the fresh voice frame of a new note: pan from
/// the caller, no send, unit gain, no followers. Nothing carries over from
/// the slot's previous note.
fn VoicePool::begin(
  self : VoicePool,
  slot : VoiceSlot,
  compiled : Dsp,
  pan : Double,
) -> Unit {
  if self.prepared_graph is Some(prepared) && physical_equal(prepared, compiled) {
    self.prepared_graph = None
  }
  slot.compiled = compiled
  slot.template_generation = self.template_generation
  // WHY direct snapshot reference: `set_template` replaces the pool snapshot
  // instead of mutating it. Holding the current FixedArray preserves the note-on
  // ADSR set for later note_off without allocating a per-note copy.
  slot.adsr_authoring_indices_snapshot = self.adsr_authoring_indices
  slot.set_frame(Pan, pan)
  slot.send_gain = 0.0
  slot.gain = 1.0
  slot.follow_count = 0
}

///|
/// Choose the slot for a new note and reset its graph; the caller sets the
/// note's parameters, then `activate`s it. `None` only when compiling fails.
fn VoicePool::claim(self : VoicePool, pan~ : Double) -> VoiceSlot? {
  let slot = self.slots[self.find_slot()]
  guard self.graph_for(slot) is Some(compiled) else { return None }
  compiled.reset_runtime_state()
  self.begin(slot, compiled, pan)
  Some(slot)
}

///|
/// Gate the claimed `slot`'s envelopes on and make it the newest sounding
/// voice; returns its packed handle id.
fn VoicePool::activate_id(self : VoicePool, slot : VoiceSlot) -> Int64 {
  gate_adsrs_at(slot.compiled, slot.adsr_authoring_indices_snapshot, true)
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
  VoiceHandle::pack_parts(slot=slot.index, generation=slot.generation)
}

///|
fn VoicePool::activate(self : VoicePool, slot : VoiceSlot) -> VoiceHandle {
  ignore(self.activate_id(slot))
  VoiceHandle::from_parts(slot=slot.index, generation=slot.generation)
}

///|
/// Start a voice from a graph-control batch applied to the template's
/// defaults, or start none and change nothing when a control is rejected.
pub fn VoicePool::note_on(
  self : VoicePool,
  params : Array[GraphControl],
) -> VoiceHandle? {
  let slot = self.slots[self.find_slot()]
  guard self.graph_for(slot) is Some(compiled) else { return None }
  guard compiled.start_note(params) is Ok(_) else { return None }
  self.begin(slot, compiled, 0.0)
  Some(self.activate(slot))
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
      gate_adsrs_at(slot.compiled, slot.adsr_authoring_indices_snapshot, false)
      slot.state = VoiceState::Releasing
      true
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
      // WHY adsr_authoring_indices_snapshot: uses the indices from note_on
      // time, not the current self.adsr_authoring_indices which may have
      // changed via set_template.
      gate_adsrs_at(slot.compiled, slot.adsr_authoring_indices_snapshot, false)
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
      slot.compiled.reset_runtime_state()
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
      gate_adsrs_at(slot.compiled, slot.adsr_authoring_indices_snapshot, false)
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
    slot.compiled.reset_runtime_state()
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
      slot.set_frame(Pan, pan)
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
      slot.set_frame(Pan, pan)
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
      slot.set_frame(Gain, gain)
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
      slot.set_frame(Send, gain)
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
        Ok(slot.compiled)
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
    let compiled = slot.compiled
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
/// Controls are in score units: attack and hold in seconds, each taken to the
/// nearest value its control's domain admits. Instruments without all four
/// envelope bindings retain their event gate.
pub fn[C : @control.ControlSource] BoundVoicePool::note_gate(
  self : BoundVoicePool,
  controls : C,
) -> NoteGate {
  guard self.holds(controls) else { return EventEnd }
  let attack = controls.value(Attack).unwrap_or(self.gate_attack.unwrap_or(0.0))
  AfterSeconds({
    seconds: @control.Control::Attack.project(attack) +
    @control.Control::Hold.project(controls.value(Hold).unwrap_or(0.0)),
  })
}

///|
fn[C : @control.ControlSource] BoundVoicePool::holds(
  self : BoundVoicePool,
  controls : C,
) -> Bool {
  !controls.value(Hold).is_absent() && !self.gate_attack.is_absent()
}
