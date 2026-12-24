///|
/// Single-engine top-down iterative affine-transform stack VM (`TransformVM`).
///
/// - One unified `eval_stack` handles interval queries, `Instruments` voice
///   point-lookups, discrete `ModulateControl` point-lookups, and `Slice`
///   body point-lookups via `is_point` + `before` on the shared SoA stack.
/// - `Sequence` and `Weighted` compile to one instruction (`OpWeighted`).
/// - `Chord` compiles to `OpStack` of `OpPlay`; `Jux` compiles to `OpStack`
///   of `OpSetCtrl(..., Pan, -1.0 / 1.0)`.
/// - All fixed stack/nesting budgets are statically verified at compile time
///   (`VmCompileError`).
/// - Zero call-stack recursion and zero Native C heap allocations in
///   `TransformVM::query`.

///|
pub const MAX_VM_FRAMES : Int32 = 128

///|
pub const MAX_VM_CONTROLS : Int32 = 24

///|
pub const MAX_VM_DEGRADES : Int32 = 8

///|
pub const MAX_VM_VOICE_LAYERS : Int32 = 4

///|
pub const MAX_VM_CTRL_LAYERS : Int32 = 8

///|
pub const MAX_VM_REFS : Int32 = 8

///|
pub const MAX_VM_POINT_MATCHES : Int32 = 8

///|
#derive(Eq, Debug)
pub(all) suberror VmCompileError {
  ControlLimitExceeded(Int32)
  DegradeDepthExceeded(Int32)
  VoiceDepthExceeded(Int32)
  ControlLayerDepthExceeded(Int32)
  RefDepthExceeded(Int32)
  StackDepthExceeded(Int32)
}

///|
pub impl Show for VmCompileError with fn output(self, logger) {
  match self {
    ControlLimitExceeded(n) =>
      logger.write_string("VM control slot limit exceeded (\{n})")
    DegradeDepthExceeded(n) =>
      logger.write_string("VM degrade nesting limit exceeded (\{n})")
    VoiceDepthExceeded(n) =>
      logger.write_string("VM voice nesting limit exceeded (\{n})")
    ControlLayerDepthExceeded(n) =>
      logger.write_string("VM control layer nesting limit exceeded (\{n})")
    RefDepthExceeded(n) =>
      logger.write_string("VM reference nesting limit exceeded (\{n})")
    StackDepthExceeded(n) =>
      logger.write_string("VM frame stack depth exceeded (\{n})")
  }
}

///|
priv enum VmOp {
  OpSilence
  /// Unified sound leaf: `(sound_idx, pitch, atom_idx)`.
  OpPlay(Int32, Double, Int32)
  /// Voice leaf for `Instruments` point-lookup: `sound_idx`.
  OpVoice(Int32)
  /// Control value leaf for `ModulateControl` point-lookup: `(slot, value)`.
  OpCtrlVal(Int32, Double)
  /// Control bus leaf for `ModulateControl` point-lookup: `(slot, bus_id)`.
  OpCtrlBus(Int32, Int32)
  /// Slice index leaf for `Slice` interval driver: `(begin, end)`.
  OpSliceIdx(Double, Double)
  /// Unified cycle-subdivision instruction covering `Sequence` and `Weighted`.
  OpWeighted(Int32, Int32, Int32)
  OpStack(Int32, Int32)
  /// Unified time-scale instruction (`Fast(f)` -> `f`, `Slow(f)` -> `1/f`).
  OpScale(Int32, @time.Rational)
  OpRev(Int32)
  OpIter(Int32, Int64)
  OpLoopCycle(Int32, Int64, Int64)
  OpScramble(Int32, Int64, UInt64, Int32)
  OpPly(Int32, Int32)
  OpEvery(Int32, Int32, Int64)
  OpEuclid(Int32, @rhythm.Rhythm)
  OpDegrade(Int32, Int32, UInt64)
  OpInstruments(Int32, Int32)
  /// `(body, idx_root, begin_slot, end_slot)`.
  OpSlice(Int32, Int32, Int32, Int32)
  OpRef(Int32, Int32)
  OpSetCtrl(Int32, Int32, Double)
  OpFollow(Int32, Int32, Int32)
  OpModCtrl(Int32, Int32)
}

///|
/// A continuous or one-shot modulation bus attached to an event control slot.
pub struct VmBus {
  shape : SignalShape
  low : Double
  high : Double
  rate : @pattern.TimeScale
  control : @control.Control
  source : @identity.SourceAtomId?
}

///|
/// Evaluate this modulation bus at exact musical time `time`.
pub fn VmBus::eval(
  self : VmBus,
  time : @time.Rational,
  before~ : Bool = false,
) -> Double {
  let scaled = time * self.rate.factor()
  let is_int = scaled.is_integer()
  let cycle = if before && is_int {
    scaled.floor() - 1L
  } else {
    scaled.floor()
  }
  let phase = scaled.fract()
  let raw = self.shape.value_at_parts(cycle, phase, before)
  @control.interpolate(self.low, self.high, raw)
}

///|
/// A modulation bus bound to a specific affine local coordinate frame
/// (`out = scale * local + offset`), preserving exact onset and continuous
/// sampling under enclosing `Fast`, `Slow`, `Reverse`, `Sequence`, and `Song`
/// transforms.
#valtype
pub struct VmBusBinding {
  bus_id : Int32
  scale : @time.Rational
  offset : @time.Rational
}

///|
fn VmBusBinding::empty() -> VmBusBinding {
  { bus_id: -1, scale: @time.Rational::one(), offset: @time.Rational::zero(), }
}

///|
/// Map an output time `t_out` back into this bus's local coordinate frame and
/// sample it (matching ADR-0024 `ControlSignal::through` semantics).
pub fn VmBusBinding::eval_at(
  self : VmBusBinding,
  prog : VmProgram,
  t_out : @time.Rational,
) -> Double {
  let t_local = (t_out - self.offset) / self.scale
  prog.buses[self.bus_id].eval(t_local, before=self.scale.is_negative())
}

///|
/// Reference provenance entry recorded for `PatternExprKind::Reference`.
pub struct VmRef {
  node_id : @identity.PatternNodeId
  label : String?
  binding : ReferenceBinding?
}

///|
/// A single section placement for `VmProgram::compile_song`.
pub struct VmSongSection {
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
  root : PatternExpr
}

///|
pub fn VmSongSection::VmSongSection(
  start~ : @time.Rational,
  end~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  root~ : PatternExpr,
) -> VmSongSection {
  { start, end, rate, root, }
}

///|
#valtype
priv struct VmSection {
  start : @time.Rational
  end : @time.Rational
  rate : @time.Rational
  root : Int32
}

///|
priv enum VmMode {
  VmLoop(Int32)
  VmSong(ReadOnlyArray[VmSection], @time.Rational, Bool)
}

///|
/// Immutable compiled bytecode program executed by `TransformVM`.
pub struct VmProgram {
  priv ops : ReadOnlyArray[VmOp]
  priv children : ReadOnlyArray[Int32]
  priv weights : ReadOnlyArray[Int32]
  sounds : ReadOnlyArray[@sound.Sound]
  control_keys : ReadOnlyArray[@control.Control]
  buses : ReadOnlyArray[VmBus]
  atoms : ReadOnlyArray[@identity.SourceAtomId]
  refs : ReadOnlyArray[VmRef]
  op_count : Int32
  /// Static worst-case event density per cycle.
  static_cost_per_cycle : Int64
  priv mode : VmMode
}

///|
/// Pre-allocated event row written by `TransformVM::query` with zero heap
/// allocations on the hot path.
pub struct VmEventRow {
  priv mut whole : @time.Span
  priv mut part : @time.Span
  priv mut sound_idx : Int32
  priv mut pitch : Double
  priv mut ctrl_mask : UInt32
  priv ctrl_vals : FixedArray[Double]
  priv mut bus_mask : UInt32
  priv bus_bindings : FixedArray[VmBusBinding]
  priv mut reversed : Bool
  priv mut atom_idx : Int32
  priv mut ref_len : Int32
  priv refs : FixedArray[Int32]
}

///|
pub fn VmEventRow::whole(self : VmEventRow) -> @time.Span {
  self.whole
}

///|
pub fn VmEventRow::part(self : VmEventRow) -> @time.Span {
  self.part
}

///|
pub fn VmEventRow::sound_idx(self : VmEventRow) -> Int32 {
  self.sound_idx
}

///|
pub fn VmEventRow::pitch(self : VmEventRow) -> Double {
  self.pitch
}

///|
pub fn VmEventRow::ctrl_mask(self : VmEventRow) -> UInt32 {
  self.ctrl_mask
}

///|
pub fn VmEventRow::ctrl_val(self : VmEventRow, slot : Int32) -> Double {
  self.ctrl_vals[slot]
}

///|
pub fn VmEventRow::bus_mask(self : VmEventRow) -> UInt32 {
  self.bus_mask
}

///|
pub fn VmEventRow::bus_binding(self : VmEventRow, slot : Int32) -> VmBusBinding {
  self.bus_bindings[slot]
}

///|
pub fn VmEventRow::is_reversed(self : VmEventRow) -> Bool {
  self.reversed
}

///|
pub fn VmEventRow::atom_idx(self : VmEventRow) -> Int32 {
  self.atom_idx
}

///|
pub fn VmEventRow::ref_len(self : VmEventRow) -> Int32 {
  self.ref_len
}

///|
pub fn VmEventRow::ref_id(self : VmEventRow, index : Int32) -> Int32 {
  self.refs[index]
}

///|
fn VmEventRow::empty() -> VmEventRow {
  let zero = @time.Span::cycles(0, 0)
  {
    whole: zero,
    part: zero,
    sound_idx: -1,
    pitch: 0.0,
    ctrl_mask: 0U,
    ctrl_vals: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    bus_mask: 0U,
    bus_bindings: FixedArray::make(MAX_VM_CONTROLS, VmBusBinding::empty()),
    reversed: false,
    atom_idx: -1,
    ref_len: 0,
    refs: FixedArray::make(MAX_VM_REFS, -1),
  }
}

///|
/// Materialized event returned by `VmEventRow::to_event` / `TransformVM::query_events`.
pub struct VmEvent {
  whole : @time.Span
  part : @time.Span
  value : ScoreEvent
  reversed : Bool
  atom : @identity.SourceAtomId?
  refs : Array[VmRef]
}

///|
/// Materialize this row into a `VmEvent`, sampling any attached modulation
/// buses at the event onset.
pub fn VmEventRow::to_event(self : VmEventRow, prog : VmProgram) -> VmEvent {
  let mut controls = @pattern.ControlMap::empty()
  let mut m = self.ctrl_mask
  let mut slot = 0
  while m != 0U {
    if (m & 1U) != 0U {
      controls = controls.set(prog.control_keys[slot], self.ctrl_vals[slot])
    }
    m = m >> 1
    slot += 1
  }
  let mut bm = self.bus_mask
  let mut bslot = 0
  while bm != 0U {
    if (bm & 1U) != 0U {
      let binding = self.bus_bindings[bslot]
      let key = prog.control_keys[bslot]
      let sampled = binding.eval_at(prog, self.part.start)
      let bit = 1U << bslot
      let final_val = if (self.ctrl_mask & bit) != 0U &&
        key.nesting() is Multiply {
        self.ctrl_vals[bslot] * sampled
      } else {
        sampled
      }
      controls = controls.set(key, final_val)
    }
    bm = bm >> 1
    bslot += 1
  }
  let note = @sound.Note(prog.sounds[self.sound_idx], pitch=self.pitch)
  let atom = if self.atom_idx >= 0 {
    Some(prog.atoms[self.atom_idx])
  } else {
    None
  }
  let refs = Array::makei(self.ref_len, i => prog.refs[self.refs[i]])
  {
    whole: self.whole,
    part: self.part,
    value: { note, controls, },
    reversed: self.reversed,
    atom,
    refs,
  }
}

///|
/// Reusable output buffer for `TransformVM::query`.
pub struct VmOutBuf {
  priv rows : FixedArray[VmEventRow]
  priv mut count : Int32
  priv mut truncated : Bool
}

///|
pub fn VmOutBuf::VmOutBuf(capacity~ : Int32 = 256) -> VmOutBuf {
  {
    rows: FixedArray::makei(capacity, _ => VmEventRow::empty()),
    count: 0,
    truncated: false,
  }
}

///|
pub fn VmOutBuf::len(self : VmOutBuf) -> Int32 {
  self.count
}

///|
pub fn VmOutBuf::capacity(self : VmOutBuf) -> Int32 {
  self.rows.length()
}

///|
pub fn VmOutBuf::is_truncated(self : VmOutBuf) -> Bool {
  self.truncated
}

///|
#alias("_[_]")
pub fn VmOutBuf::at(self : VmOutBuf, index : Int32) -> VmEventRow {
  self.rows[index]
}

///|
#valtype
priv struct FrameHdr {
  node : Int32
  query : @time.Span
  scale : @time.Rational
  offset : @time.Rational
  age_scale : @time.Rational
  age_offset : @time.Rational
  ply : Int32
  ctrl_mask : UInt32
  bus_mask : UInt32
  ref_len : Int32
  degrade_len : Int32
  voice_len : Int32
  ctrl_layer_len : Int32
  slice_body : Int32
  slice_scale : @time.Rational
  slice_offset : @time.Rational
  slice_begin_slot : Int32
  slice_end_slot : Int32
  is_point : Bool
  before : Bool
}

///|
fn FrameHdr::root(
  node : Int32,
  query : @time.Span,
  scale~ : @time.Rational = @time.Rational::one(),
  offset~ : @time.Rational = @time.Rational::zero(),
  age_scale~ : @time.Rational = @time.Rational::one(),
  age_offset~ : @time.Rational = @time.Rational::zero(),
  is_point~ : Bool = false,
  before~ : Bool = false,
) -> FrameHdr {
  {
    node,
    query,
    scale,
    offset,
    age_scale,
    age_offset,
    ply: 1,
    ctrl_mask: 0U,
    bus_mask: 0U,
    ref_len: 0,
    degrade_len: 0,
    voice_len: 0,
    ctrl_layer_len: 0,
    slice_body: -1,
    slice_scale: @time.Rational::one(),
    slice_offset: @time.Rational::zero(),
    slice_begin_slot: -1,
    slice_end_slot: -1,
    is_point,
    before,
  }
}

///|
#valtype
priv struct DegradeEntry {
  seed : Int32
  threshold : UInt64
  scale : @time.Rational
  offset : @time.Rational
}

///|
#valtype
priv struct LayerEntry {
  root : Int32
  scale : @time.Rational
  offset : @time.Rational
  age_scale : @time.Rational
  age_offset : @time.Rational
}

///|
#valtype
priv struct CtrlMatch {
  slot : Int32
  is_bus : Bool
  val : Double
  bus_id : Int32
}

///|
#valtype
priv struct BodyMatch {
  sound_idx : Int32
  pitch : Double
  atom_idx : Int32
  ctrl_mask : UInt32
  bus_mask : UInt32
  ref_len : Int32
}

///|
/// Reusable zero-allocation iterative stack VM for executing `VmProgram`.
pub struct TransformVM {
  priv frames : FixedArray[FrameHdr]
  priv ctrl_vals : FixedArray[Double]
  priv bus_bindings : FixedArray[VmBusBinding]
  priv ref_ids : FixedArray[Int32]
  priv degrades : FixedArray[DegradeEntry]
  priv voices : FixedArray[LayerEntry]
  priv ctrl_layers : FixedArray[LayerEntry]
  priv mut resolved_voice : Int32
  priv ctrl_matches : FixedArray[CtrlMatch]
  priv mut ctrl_match_count : Int32
  priv body_matches : FixedArray[BodyMatch]
  priv body_ctrl_vals : FixedArray[Double]
  priv body_bus_bindings : FixedArray[VmBusBinding]
  priv body_ref_ids : FixedArray[Int32]
  priv mut body_match_count : Int32
  priv mut slice_idx_hits : Int32
  priv mut sp : Int32
}

///|
pub fn TransformVM::TransformVM() -> TransformVM {
  let zero_rat = @time.Rational::zero()
  let one_rat = @time.Rational::one()
  let empty_hdr = FrameHdr::root(0, @time.Span::cycles(0, 0))
  let empty_deg : DegradeEntry = {
    seed: 0,
    threshold: 0UL,
    scale: one_rat,
    offset: zero_rat,
  }
  let empty_layer : LayerEntry = {
    root: 0,
    scale: one_rat,
    offset: zero_rat,
    age_scale: one_rat,
    age_offset: zero_rat,
  }
  let empty_cm : CtrlMatch = { slot: 0, is_bus: false, val: 0.0, bus_id: -1, }
  let empty_bm : BodyMatch = {
    sound_idx: -1,
    pitch: 0.0,
    atom_idx: -1,
    ctrl_mask: 0U,
    bus_mask: 0U,
    ref_len: 0,
  }
  // Slots 0..MAX_VM_FRAMES-1: active stack;
  // MAX_VM_FRAMES: interval scratch; MAX_VM_FRAMES+1: point scratch;
  // MAX_VM_FRAMES+2: per-leaf resolved controls scratch.
  let slots = MAX_VM_FRAMES + 2
  let ctrl_slots = MAX_VM_FRAMES + 3
  {
    frames: FixedArray::make(MAX_VM_FRAMES, empty_hdr),
    ctrl_vals: FixedArray::make(ctrl_slots * MAX_VM_CONTROLS, 0.0),
    bus_bindings: FixedArray::make(
      ctrl_slots * MAX_VM_CONTROLS,
      VmBusBinding::empty(),
    ),
    ref_ids: FixedArray::make(slots * MAX_VM_REFS, -1),
    degrades: FixedArray::make(slots * MAX_VM_DEGRADES, empty_deg),
    voices: FixedArray::make(slots * MAX_VM_VOICE_LAYERS, empty_layer),
    ctrl_layers: FixedArray::make(slots * MAX_VM_CTRL_LAYERS, empty_layer),
    resolved_voice: -1,
    ctrl_matches: FixedArray::make(MAX_VM_POINT_MATCHES, empty_cm),
    ctrl_match_count: 0,
    body_matches: FixedArray::make(MAX_VM_POINT_MATCHES, empty_bm),
    body_ctrl_vals: FixedArray::make(
      MAX_VM_POINT_MATCHES * MAX_VM_CONTROLS,
      0.0,
    ),
    body_bus_bindings: FixedArray::make(
      MAX_VM_POINT_MATCHES * MAX_VM_CONTROLS,
      VmBusBinding::empty(),
    ),
    body_ref_ids: FixedArray::make(MAX_VM_POINT_MATCHES * MAX_VM_REFS, -1),
    body_match_count: 0,
    slice_idx_hits: 0,
    sp: 0,
  }
}
