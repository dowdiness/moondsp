///|
/// Single-engine top-down iterative affine-transform stack VM (`TransformVM`).
///
/// - One unified `eval_stack` handles interval queries, `Instruments` voice
///   point-lookups, `ModulateControl` point-lookups, and `Slice` body/index
///   point-lookups via `is_point` + `before` on flat LIFO `Trail[T]` arenas
///   (O(1) frame push, zero `copy_env`, zero scratch slots).
/// - All controls (`SetControl`, `Follow` continuous/one-shot buses, and
///   `ModulateControl` pattern trees) are recorded in exact outer-to-inner
///   nesting order in a unified `VmCtrlLayer` trail and evaluated at each
///   event's `part.start`, preserving ADR-0019/ADR-0024 nesting and multi-bus
///   multiplication semantics.
/// - Zero-cost newtype IDs (`OpId`, `SoundId`, `CtrlSlot`, `BusId`, `AtomId`,
///   `RefId`, `SliceId`, `CtrlMask`), `#valtype` `Affine`/`TrailRange`, and
///   labeled `VmOp` payloads eliminate raw-integer operand mixups.
/// - All fixed stack/nesting budgets are statically verified in O(V + E) time
///   over the compiled DAG (`VmCompileError`).
/// - Zero call-stack recursion and zero Native C heap allocations in
///   `TransformVM::query`.

///|
#internal(score_compilation)
pub const MAX_VM_FRAMES : Int32 = 256

///|
#internal(score_compilation)
pub const MAX_VM_CONTROLS : Int32 = 24

///|
#internal(score_compilation)
pub const MAX_VM_DEGRADES : Int32 = 16

///|
#internal(score_compilation)
pub const MAX_VM_VOICE_LAYERS : Int32 = 16

///|
#internal(score_compilation)
pub const MAX_VM_CTRL_LAYERS : Int32 = 32

///|
#internal(score_compilation)
pub const MAX_VM_REFS : Int32 = 8

///|
#internal(score_compilation)
pub const MAX_VM_POINT_MATCHES : Int32 = 64

///|
const CTRL_TRAIL_CAP : Int32 = 128

///|
const DEGRADE_TRAIL_CAP : Int32 = 64

///|
const VOICE_TRAIL_CAP : Int32 = 64

///|
const REF_TRAIL_CAP : Int32 = 32

///|
const SLICE_TRAIL_CAP : Int32 = 32

///|
const BODY_CTRL_POOL_CAP : Int32 = 256

///|
const BODY_REF_POOL_CAP : Int32 = 128

///|
/// Zero-cost unboxed index newtypes for bytecode and table references.
priv struct OpId(Int32)

///|
priv struct SoundId(Int32)

///|
fn SoundId::none() -> SoundId {
  SoundId(-1)
}

///|
fn SoundId::is_some(self : SoundId) -> Bool {
  self.0 >= 0
}

///|
priv struct CtrlSlot(Int32)

///|
fn CtrlSlot::none() -> CtrlSlot {
  CtrlSlot(-1)
}

///|
fn CtrlSlot::is_some(self : CtrlSlot) -> Bool {
  self.0 >= 0
}

///|
fn CtrlSlot::bit(self : CtrlSlot) -> UInt32 {
  1U << self.0
}

///|
priv struct BusId(Int32)

///|
fn BusId::none() -> BusId {
  BusId(-1)
}

///|
priv struct AtomId(Int32)

///|
fn AtomId::none() -> AtomId {
  AtomId(-1)
}

///|
fn AtomId::is_some(self : AtomId) -> Bool {
  self.0 >= 0
}

///|
priv struct RefId(Int32)

///|
fn RefId::none() -> RefId {
  RefId(-1)
}

///|
priv struct SliceId(Int32)

///|
fn SliceId::none() -> SliceId {
  SliceId(-1)
}

///|
fn SliceId::is_some(self : SliceId) -> Bool {
  self.0 >= 0
}

///|
/// Zero-cost control slot bitset with O(popcount) iteration via `ctz()`.
priv struct CtrlMask(UInt32)

///|
fn CtrlMask::empty() -> CtrlMask {
  CtrlMask(0U)
}

///|
fn CtrlMask::has(self : CtrlMask, slot : CtrlSlot) -> Bool {
  (self.0 & slot.bit()) != 0U
}

///|
fn CtrlMask::insert(self : CtrlMask, slot : CtrlSlot) -> CtrlMask {
  CtrlMask(self.0 | slot.bit())
}

///|
fn CtrlMask::is_empty(self : CtrlMask) -> Bool {
  self.0 == 0U
}

///|
fn CtrlMask::first_slot(self : CtrlMask) -> CtrlSlot {
  CtrlSlot(self.0.ctz())
}

///|
fn CtrlMask::without_lowest(self : CtrlMask) -> CtrlMask {
  CtrlMask(self.0 & (self.0 - 1U))
}

///|
/// Monomorphized fixed-capacity LIFO stack / arena (zero Native C allocation).
priv struct Trail[T] {
  buf : FixedArray[T]
  mut len : Int32
}

///|
fn[T] Trail::make(cap : Int32, init : T) -> Trail[T] {
  { buf: FixedArray::make(cap, init), len: 0, }
}

///|
fn[T] Trail::push(self : Trail[T], item : T) -> Unit raise VmQueryError {
  guard self.len < self.buf.length() else { raise BudgetExceeded }
  self.buf[self.len] = item
  self.len += 1
}

///|
fn[T] Trail::rewind(self : Trail[T], mark : Int32) -> Unit {
  self.len = mark
}

///|
fn[T] Trail::clear(self : Trail[T]) -> Unit {
  self.len = 0
}

///|
#alias("_[_]")
fn[T] Trail::at(self : Trail[T], index : Int32) -> T {
  self.buf[index]
}

///|
#alias("_[_]=_")
fn[T] Trail::set(self : Trail[T], index : Int32, value : T) -> Unit {
  self.buf[index] = value
}

///|
fn[T] Trail::append_range(
  self : Trail[T],
  src : Trail[T],
  range : TrailRange,
) -> TrailRange raise VmQueryError {
  let base = self.len
  let count = range.len()
  guard base + count <= self.buf.length() else { raise BudgetExceeded }
  for i in range.base..<range.end {
    self.buf[self.len] = src.buf[i]
    self.len += 1
  }
  { base, end: self.len, }
}

///|
/// Half-open slice `[base, end)` inside a flat `Trail[T]`.
#valtype
priv struct TrailRange {
  base : Int32
  end : Int32
}

///|
fn TrailRange::at(mark : Int32) -> TrailRange {
  { base: mark, end: mark, }
}

///|
fn TrailRange::len(self : TrailRange) -> Int32 {
  self.end - self.base
}

///|
fn TrailRange::is_empty(self : TrailRange) -> Bool {
  self.base == self.end
}

///|
fn TrailRange::with_end(self : TrailRange, end : Int32) -> TrailRange {
  { base: self.base, end, }
}

///|
/// Exact affine coordinate transform `t_out = scale * t_local + offset`.
#valtype
priv struct Affine {
  scale : @time.Rational
  offset : @time.Rational
}

///|
fn Affine::identity() -> Affine {
  { scale: @time.Rational::one(), offset: @time.Rational::zero(), }
}

///|
fn Affine::is_reversed(self : Affine) -> Bool {
  self.scale.is_negative()
}

///|
fn Affine::edge_of(self : Affine, span : @time.Span) -> @time.Rational {
  if self.scale.is_negative() {
    span.end
  } else {
    span.start
  }
}

///|

///|
#internal(score_compilation)
#derive(Eq, Debug)
pub(all) suberror VmQueryError {
  TimeOverflow
  BudgetExceeded
}

///|
pub impl Show for VmQueryError with fn output(self, logger) {
  match self {
    TimeOverflow => logger.write_string("VM time arithmetic overflow")
    BudgetExceeded => logger.write_string("VM runtime budget exceeded")
  }
}

///|
#internal(score_compilation)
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
  OpPlay(sound~ : SoundId, pitch~ : Double, atom~ : AtomId)
  OpVoice(sound~ : SoundId)
  OpCtrlVal(slot~ : CtrlSlot, value~ : Double)
  OpCtrlBus(slot~ : CtrlSlot, bus~ : BusId)
  OpSliceIdx(begin~ : Double, end~ : Double)
  OpWeighted(start~ : Int32, len~ : Int32, total_weight~ : Int32)
  OpStack(start~ : Int32, len~ : Int32)
  OpScale(child~ : OpId, factor~ : @time.Rational)
  OpRev(child~ : OpId)
  OpIter(child~ : OpId, cycles~ : Int64)
  OpLoopCycle(child~ : OpId, start~ : Int64, cycles~ : Int64)
  OpScramble(child~ : OpId, slots~ : Int64, threshold~ : UInt64, seed~ : Int32)
  OpPly(child~ : OpId, count~ : Int32)
  OpEvery(base~ : OpId, alt~ : OpId, cycles~ : Int64)
  OpEuclid(child~ : OpId, rhythm~ : @rhythm.Rhythm)
  OpDegrade(child~ : OpId, seed~ : Int32, threshold~ : UInt64)
  OpInstruments(child~ : OpId, voices~ : OpId)
  OpSlice(
    body~ : OpId,
    idx~ : OpId,
    begin_slot~ : CtrlSlot,
    end_slot~ : CtrlSlot,
  )
  OpRef(child~ : OpId, ref_id~ : RefId)
  OpSetCtrl(child~ : OpId, slot~ : CtrlSlot, value~ : Double)
  OpFollow(child~ : OpId, slot~ : CtrlSlot, bus~ : BusId)
  OpModCtrl(child~ : OpId, ctrl~ : OpId)
}

///|
/// A continuous or one-shot modulation bus compiled from `SignalShape`.
#internal(score_compilation)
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
#internal(score_compilation)
pub fn VmBus::eval(
  self : VmBus,
  time : @time.Rational,
  before~ : Bool = false,
) -> Double raise VmQueryError {
  let scaled = time.mul_checked(self.rate.factor()) catch {
    _ => raise TimeOverflow
  }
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
/// Reference provenance entry recorded for `PatternExprKind::Reference`.
#internal(score_compilation)
pub struct VmRef {
  node_id : @identity.PatternNodeId
  label : String?
  binding : ReferenceBinding?
}

///|
/// A single section placement for `VmProgram::compile_song`.
#internal(score_compilation)
pub struct VmSongSection {
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
  root : PatternExpr
}

///|
#internal(score_compilation)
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
  root : OpId
}

///|
priv enum VmMode {
  VmLoop(OpId)
  VmSong(ReadOnlyArray[VmSection], @time.Rational, Bool)
}

///|
/// Immutable compiled bytecode program executed by `TransformVM`.
#internal(score_compilation)
pub struct VmProgram {
  priv ops : ReadOnlyArray[VmOp]
  priv children : ReadOnlyArray[OpId]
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
#internal(score_compilation)
pub struct VmEventRow {
  priv mut whole : @time.Span
  priv mut part : @time.Span
  priv mut sound : SoundId
  priv mut pitch : Double
  priv mut ctrl_mask : CtrlMask
  priv ctrl_vals : FixedArray[Double]
  priv mut reversed : Bool
  priv mut atom : AtomId
  priv mut ref_len : Int32
  priv refs : FixedArray[RefId]
}

///|
#internal(score_compilation)
pub fn VmEventRow::whole(self : VmEventRow) -> @time.Span {
  self.whole
}

///|
#internal(score_compilation)
pub fn VmEventRow::part(self : VmEventRow) -> @time.Span {
  self.part
}

///|
#internal(score_compilation)
pub fn VmEventRow::sound_idx(self : VmEventRow) -> Int32 {
  self.sound.0
}

///|
#internal(score_compilation)
pub fn VmEventRow::pitch(self : VmEventRow) -> Double {
  self.pitch
}

///|
#internal(score_compilation)
pub fn VmEventRow::ctrl_mask(self : VmEventRow) -> UInt32 {
  self.ctrl_mask.0
}

///|
#internal(score_compilation)
pub fn VmEventRow::ctrl_val(self : VmEventRow, slot : Int32) -> Double {
  self.ctrl_vals[slot]
}

///|
#internal(score_compilation)
pub fn VmEventRow::is_reversed(self : VmEventRow) -> Bool {
  self.reversed
}

///|
#internal(score_compilation)
pub fn VmEventRow::atom_idx(self : VmEventRow) -> Int32 {
  self.atom.0
}

///|
#internal(score_compilation)
pub fn VmEventRow::ref_len(self : VmEventRow) -> Int32 {
  self.ref_len
}

///|
#internal(score_compilation)
pub fn VmEventRow::ref_id(self : VmEventRow, index : Int32) -> Int32 {
  self.refs[index].0
}

///|
fn VmEventRow::empty() -> VmEventRow {
  let zero = @time.Span::cycles(0, 0)
  {
    whole: zero,
    part: zero,
    sound: SoundId::none(),
    pitch: 0.0,
    ctrl_mask: CtrlMask::empty(),
    ctrl_vals: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    reversed: false,
    atom: AtomId::none(),
    ref_len: 0,
    refs: FixedArray::make(MAX_VM_REFS, RefId::none()),
  }
}

///|
/// Materialized event returned by `VmEventRow::to_event` / `TransformVM::query_events`.
#internal(score_compilation)
pub struct VmEvent {
  whole : @time.Span
  part : @time.Span
  value : ScoreEvent
  reversed : Bool
  atom : @identity.SourceAtomId?
  refs : Array[VmRef]
}

///|
/// Materialize this row into a `VmEvent`. All controls (static, continuous
/// buses, and discrete control patterns) are resolved at `self.part.start`.
#internal(score_compilation)
pub fn VmEventRow::to_event(self : VmEventRow, prog : VmProgram) -> VmEvent {
  let mut controls = @pattern.ControlMap::empty()
  let mut m = self.ctrl_mask
  while !m.is_empty() {
    let slot = m.first_slot()
    controls = controls.set(prog.control_keys[slot.0], self.ctrl_vals[slot.0])
    m = m.without_lowest()
  }
  let note = @sound.Note(prog.sounds[self.sound.0], pitch=self.pitch)
  let atom = if self.atom.is_some() {
    Some(prog.atoms[self.atom.0])
  } else {
    None
  }
  let refs = Array::makei(self.ref_len, i => prog.refs[self.refs[i].0])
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
/// `truncated` is set exclusively when `out.rows` capacity is exceeded.
#internal(score_compilation)
pub struct VmOutBuf {
  priv rows : FixedArray[VmEventRow]
  priv mut count : Int32
  priv mut truncated : Bool
}

///|
#internal(score_compilation)
pub fn VmOutBuf::VmOutBuf(capacity~ : Int32 = 256) -> VmOutBuf {
  {
    rows: FixedArray::makei(capacity, _ => VmEventRow::empty()),
    count: 0,
    truncated: false,
  }
}

///|
#internal(score_compilation)
pub fn VmOutBuf::len(self : VmOutBuf) -> Int32 {
  self.count
}

///|
#internal(score_compilation)
pub fn VmOutBuf::capacity(self : VmOutBuf) -> Int32 {
  self.rows.length()
}

///|
#internal(score_compilation)
pub fn VmOutBuf::is_truncated(self : VmOutBuf) -> Bool {
  self.truncated
}

///|
#internal(score_compilation)
#alias("_[_]")
pub fn VmOutBuf::at(self : VmOutBuf, index : Int32) -> VmEventRow {
  self.rows[index]
}

///|
/// Unit enum (unboxed integer on Native C) distinguishing control layers.
priv enum CtrlLayerKind {
  Static
  Bus
  Tree
}

///|
/// Unified control operation recorded in exact outer-to-inner nesting order
/// (and reused for `ModulateControl` point-query matches).
#valtype
priv struct VmCtrlLayer {
  kind : CtrlLayerKind
  slot : CtrlSlot
  bus : BusId
  ctrl_root : OpId
  value : Double
  time : Affine
  age : Affine
}

///|
fn VmCtrlLayer::static_val(slot : CtrlSlot, value : Double) -> VmCtrlLayer {
  {
    kind: Static,
    slot,
    bus: BusId::none(),
    ctrl_root: OpId(0),
    value,
    time: Affine::identity(),
    age: Affine::identity(),
  }
}

///|
fn VmCtrlLayer::bus_layer(
  slot : CtrlSlot,
  bus : BusId,
  time : Affine,
  age : Affine,
) -> VmCtrlLayer {
  { kind: Bus, slot, bus, ctrl_root: OpId(0), value: 0.0, time, age, }
}

///|
fn VmCtrlLayer::tree_layer(
  ctrl_root : OpId,
  time : Affine,
  age : Affine,
) -> VmCtrlLayer {
  {
    kind: Tree,
    slot: CtrlSlot::none(),
    bus: BusId::none(),
    ctrl_root,
    value: 0.0,
    time,
    age,
  }
}

///|
#valtype
priv struct SliceEnv {
  body : OpId
  time : Affine
  age : Affine
  begin_slot : CtrlSlot
  end_slot : CtrlSlot
}

///|
fn SliceEnv::empty() -> SliceEnv {
  {
    body: OpId(0),
    time: Affine::identity(),
    age: Affine::identity(),
    begin_slot: CtrlSlot::none(),
    end_slot: CtrlSlot::none(),
  }
}

///|
#valtype
priv struct FrameHdr {
  node : OpId
  query : @time.Span
  time : Affine
  age : Affine
  ply : Int32
  ply_rev : Bool
  ctrls : TrailRange
  degrades : TrailRange
  voices : TrailRange
  refs : TrailRange
  slice : SliceId
  slice_end : Int32
  is_point : Bool
  before : Bool
}

///|
fn FrameHdr::make(
  node : OpId,
  query : @time.Span,
  time : Affine,
  age : Affine,
  ctrls : TrailRange,
  degrades : TrailRange,
  voices : TrailRange,
  refs : TrailRange,
  slice_end : Int32,
  is_point : Bool,
  before : Bool,
) -> FrameHdr {
  {
    node,
    query,
    time,
    age,
    ply: 1,
    ply_rev: false,
    ctrls,
    degrades,
    voices,
    refs,
    slice: SliceId::none(),
    slice_end,
    is_point,
    before,
  }
}

///|
fn FrameHdr::root(
  node : OpId,
  query : @time.Span,
  time : Affine,
  age : Affine,
) -> FrameHdr {
  let z = TrailRange::at(0)
  FrameHdr::make(node, query, time, age, z, z, z, z, 0, false, false)
}

///|
#valtype
priv struct DegradeEntry {
  seed : Int32
  threshold : UInt64
  time : Affine
  outer_ply : Int32
}

///|
#valtype
priv struct VoiceLayer {
  root : OpId
  time : Affine
  outer_ply : Int32
}

///|
#valtype
priv struct BodyMatch {
  sound : SoundId
  pitch : Double
  atom : AtomId
  ctrls : TrailRange
  refs : TrailRange
}

///|
/// Reusable zero-allocation iterative stack VM for executing `VmProgram`.
/// All lexical environments (`ctrl`, `degrade`, `voice`, `ref`, `slice`) and
/// frame/match scratch arenas are uniform `Trail[T]` instances.
#internal(score_compilation)
pub struct TransformVM {
  priv frames : Trail[FrameHdr]
  priv ctrl_trail : Trail[VmCtrlLayer]
  priv degrade_trail : Trail[DegradeEntry]
  priv voice_trail : Trail[VoiceLayer]
  priv ref_trail : Trail[RefId]
  priv slice_trail : Trail[SliceEnv]
  priv mut resolved_voice : SoundId
  priv ctrl_matches : Trail[VmCtrlLayer]
  priv tree_vals : FixedArray[Double]
  priv body_matches : Trail[BodyMatch]
  priv body_ctrl_pool : Trail[VmCtrlLayer]
  priv body_ref_pool : Trail[RefId]
  priv mut slice_idx_hits : Int32
}

///|
#internal(score_compilation)
pub fn TransformVM::TransformVM() -> TransformVM {
  let empty_hdr = FrameHdr::root(
    OpId(0),
    @time.Span::cycles(0, 0),
    Affine::identity(),
    Affine::identity(),
  )
  let empty_ctrl = VmCtrlLayer::static_val(CtrlSlot::none(), 0.0)
  let empty_deg : DegradeEntry = {
    seed: 0,
    threshold: 0UL,
    time: Affine::identity(),
    outer_ply: 1,
  }
  let empty_voice : VoiceLayer = {
    root: OpId(0),
    time: Affine::identity(),
    outer_ply: 1,
  }
  let empty_bm : BodyMatch = {
    sound: SoundId::none(),
    pitch: 0.0,
    atom: AtomId::none(),
    ctrls: TrailRange::at(0),
    refs: TrailRange::at(0),
  }
  {
    frames: Trail::make(MAX_VM_FRAMES, empty_hdr),
    ctrl_trail: Trail::make(CTRL_TRAIL_CAP, empty_ctrl),
    degrade_trail: Trail::make(DEGRADE_TRAIL_CAP, empty_deg),
    voice_trail: Trail::make(VOICE_TRAIL_CAP, empty_voice),
    ref_trail: Trail::make(REF_TRAIL_CAP, RefId::none()),
    slice_trail: Trail::make(SLICE_TRAIL_CAP, SliceEnv::empty()),
    resolved_voice: SoundId::none(),
    ctrl_matches: Trail::make(MAX_VM_POINT_MATCHES, empty_ctrl),
    tree_vals: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    body_matches: Trail::make(MAX_VM_POINT_MATCHES, empty_bm),
    body_ctrl_pool: Trail::make(BODY_CTRL_POOL_CAP, empty_ctrl),
    body_ref_pool: Trail::make(BODY_REF_POOL_CAP, RefId::none()),
    slice_idx_hits: 0,
  }
}
