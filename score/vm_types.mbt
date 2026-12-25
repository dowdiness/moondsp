///|
/// Single-engine top-down iterative affine-transform stack VM (`ScoreVM`).
///
/// - One unified `eval_stack` handles interval queries, `Instruments` voice
///   point-lookups, `ModulateControl` point-lookups, and `Slice` body/index
///   point-lookups via `QueryKind` on flat LIFO `Trail[T]` arenas (O(1) frame
///   push, zero environment copying, zero scratch slots).
/// - All controls (`SetControl`, `FollowSignal`, and `ModulateControl`) are
///   recorded in exact outer-to-inner nesting order in a unified `ControlLayer`
///   trail and evaluated at each event's `part.start`, preserving ADR-0019 and
///   ADR-0024 nesting and multi-bus multiplication semantics.
/// - Zero-cost newtype IDs (`InstructionId`, `SoundId`, `ControlSlot`, `BusId`,
///   `AtomId`, `AnchorId`, `SliceId`, `ControlMask`), `#valtype` `Affine` /
///   `TrailRange` / `TrailMarks`, and labeled `Instruction` payloads make every
///   operand self-explanatory and type-safe.
/// - All fixed stack/nesting budgets are statically verified in O(V + E) time
///   over the compiled DAG (`VmCompileError`).
/// - Zero call-stack recursion and zero Native C heap allocations in
///   `ScoreVM::query`.

///|
#internal(score_compilation)
pub const MAX_VM_FRAMES : Int32 = 256

///|
#internal(score_compilation)
pub const MAX_VM_CONTROLS : Int32 = 24

///|
#internal(score_compilation)
pub const MAX_VM_DEGRADE_DEPTH : Int32 = 16

///|
#internal(score_compilation)
pub const MAX_VM_VOICE_DEPTH : Int32 = 16

///|
#internal(score_compilation)
pub const MAX_VM_CONTROL_DEPTH : Int32 = 32

///|
#internal(score_compilation)
pub const MAX_VM_REFERENCE_DEPTH : Int32 = 8

///|
#internal(score_compilation)
pub const MAX_VM_POINT_MATCHES : Int32 = 64

///|
const CONTROL_TRAIL_CAPACITY : Int32 = 128

///|
const DEGRADE_TRAIL_CAPACITY : Int32 = 64

///|
const VOICE_TRAIL_CAPACITY : Int32 = 64

///|
const REFERENCE_TRAIL_CAPACITY : Int32 = 32

///|
const SLICE_TRAIL_CAPACITY : Int32 = 32

///|
const BODY_CONTROL_POOL_CAPACITY : Int32 = 256

///|
const BODY_REFERENCE_POOL_CAPACITY : Int32 = 128

///|
/// Zero-cost unboxed index newtypes for bytecode and program tables.
priv struct InstructionId(Int32)

///|
priv struct SoundId(Int32)

///|
fn SoundId::none() -> SoundId {
  SoundId(-1)
}

///|
fn SoundId::is_present(self : SoundId) -> Bool {
  self.0 >= 0
}

///|
priv struct ControlSlot(Int32)

///|
fn ControlSlot::none() -> ControlSlot {
  ControlSlot(-1)
}

///|
fn ControlSlot::is_present(self : ControlSlot) -> Bool {
  self.0 >= 0
}

///|
fn ControlSlot::bit(self : ControlSlot) -> UInt32 {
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
fn AtomId::is_present(self : AtomId) -> Bool {
  self.0 >= 0
}

///|
priv struct AnchorId(Int32)

///|
fn AnchorId::none() -> AnchorId {
  AnchorId(-1)
}

///|
priv struct SliceId(Int32)

///|
fn SliceId::none() -> SliceId {
  SliceId(-1)
}

///|
fn SliceId::is_present(self : SliceId) -> Bool {
  self.0 >= 0
}

///|
/// Zero-cost control slot bitset with O(popcount) iteration via `ctz()`.
priv struct ControlMask(UInt32)

///|
fn ControlMask::empty() -> ControlMask {
  ControlMask(0U)
}

///|
fn ControlMask::has(self : ControlMask, slot : ControlSlot) -> Bool {
  (self.0 & slot.bit()) != 0U
}

///|
fn ControlMask::insert(self : ControlMask, slot : ControlSlot) -> ControlMask {
  ControlMask(self.0 | slot.bit())
}

///|
fn ControlMask::is_empty(self : ControlMask) -> Bool {
  self.0 == 0U
}

///|
fn ControlMask::first_slot(self : ControlMask) -> ControlSlot {
  ControlSlot(self.0.ctz())
}

///|
fn ControlMask::without_lowest(self : ControlMask) -> ControlMask {
  ControlMask(self.0 & (self.0 - 1U))
}

///|
/// Monomorphized fixed-capacity LIFO stack / arena (zero Native C allocation).
priv struct Trail[T] {
  buffer : FixedArray[T]
  mut length : Int32
}

///|
fn[T] Trail::make(capacity : Int32, initial : T) -> Trail[T] {
  { buffer: FixedArray::make(capacity, initial), length: 0, }
}

///|
fn[T] Trail::push(self : Trail[T], item : T) -> Unit raise VmQueryError {
  guard self.length < self.buffer.length() else { raise BudgetExceeded }
  self.buffer[self.length] = item
  self.length += 1
}

///|
fn[T] Trail::rewind(self : Trail[T], mark : Int32) -> Unit {
  self.length = mark
}

///|
fn[T] Trail::clear(self : Trail[T]) -> Unit {
  self.length = 0
}

///|
#alias("_[_]")
fn[T] Trail::at(self : Trail[T], index : Int32) -> T {
  self.buffer[index]
}

///|
#alias("_[_]=_")
fn[T] Trail::set(self : Trail[T], index : Int32, value : T) -> Unit {
  self.buffer[index] = value
}

///|
fn[T] Trail::append_range(
  self : Trail[T],
  source : Trail[T],
  range : TrailRange,
) -> TrailRange raise VmQueryError {
  let base = self.length
  let count = range.length()
  guard base + count <= self.buffer.length() else { raise BudgetExceeded }
  for index in range.base..<range.end {
    self.buffer[self.length] = source.buffer[index]
    self.length += 1
  }
  { base, end: self.length, }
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
fn TrailRange::length(self : TrailRange) -> Int32 {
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
/// Snapshot of all five lexical environment trail watermarks for O(1) save/restore.
#valtype
priv struct TrailMarks {
  controls : Int32
  degrades : Int32
  voices : Int32
  references : Int32
  slices : Int32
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
fn Affine::onset_edge(self : Affine, span : @time.Span) -> @time.Rational {
  if self.scale.is_negative() {
    span.end
  } else {
    span.start
  }
}

///|
/// Unit enum (unboxed integer on Native C) encoding the three valid query modes
/// without allowing an invalid `(Interval, before=true)` combination.
priv enum QueryKind {
  Interval
  PointAtStart
  PointBefore
}

///|
fn QueryKind::is_point(self : QueryKind) -> Bool {
  !(self is Interval)
}

///|
fn QueryKind::is_before(self : QueryKind) -> Bool {
  self is PointBefore
}

///|
fn QueryKind::from_point_direction(before : Bool) -> QueryKind {
  if before {
    PointBefore
  } else {
    PointAtStart
  }
}

///|
fn QueryKind::flipped_point(self : QueryKind) -> QueryKind {
  match self {
    PointAtStart => PointBefore
    PointBefore => PointAtStart
    Interval => Interval
  }
}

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
/// Compiled bytecode instruction executed by `ScoreVM`.
priv enum Instruction {
  Silence
  Play(sound~ : SoundId, pitch~ : Double, atom~ : AtomId)
  Voice(sound~ : SoundId)
  ControlValue(slot~ : ControlSlot, value~ : Double)
  ControlSignal(slot~ : ControlSlot, bus~ : BusId)
  SliceIndex(begin~ : Double, end~ : Double)
  Weighted(start~ : Int32, count~ : Int32, total_weight~ : Int32)
  Stack(start~ : Int32, count~ : Int32)
  Scale(child~ : InstructionId, factor~ : @time.Rational)
  Reverse(child~ : InstructionId)
  Iter(child~ : InstructionId, cycles~ : Int64)
  LoopCycle(child~ : InstructionId, start~ : Int64, cycles~ : Int64)
  Scramble(
    child~ : InstructionId,
    slots~ : Int64,
    threshold~ : UInt64,
    seed~ : Int32,
  )
  Ply(child~ : InstructionId, count~ : Int32)
  Every(base~ : InstructionId, alternate~ : InstructionId, cycles~ : Int64)
  Euclid(child~ : InstructionId, rhythm~ : @rhythm.Rhythm)
  Degrade(child~ : InstructionId, seed~ : Int32, threshold~ : UInt64)
  Instruments(child~ : InstructionId, voices~ : InstructionId)
  Slice(
    body~ : InstructionId,
    indices~ : InstructionId,
    begin_slot~ : ControlSlot,
    end_slot~ : ControlSlot,
  )
  Reference(child~ : InstructionId, anchor~ : AnchorId)
  SetControl(child~ : InstructionId, slot~ : ControlSlot, value~ : Double)
  FollowSignal(child~ : InstructionId, slot~ : ControlSlot, bus~ : BusId)
  ModulateControl(child~ : InstructionId, control~ : InstructionId)
}

///|
/// A continuous or one-shot modulation bus compiled from `SignalShape`.
#internal(score_compilation)
pub struct SignalBus {
  shape : SignalShape
  low : Double
  high : Double
  rate : @pattern.TimeScale
  control : @control.Control
  source : @identity.SourceAtomId?
}

///|
/// Sample this modulation bus at exact musical time `time`.
#internal(score_compilation)
pub fn SignalBus::sample_at(
  self : SignalBus,
  time : @time.Rational,
  before~ : Bool = false,
) -> Double raise VmQueryError {
  let scaled = time.mul_checked(self.rate.factor()) catch {
    _ => raise TimeOverflow
  }
  let is_integer = scaled.is_integer()
  let cycle = if before && is_integer {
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
pub struct ReferenceAnchor {
  node_id : @identity.PatternNodeId
  label : String?
  binding : ReferenceBinding?
}

///|
/// A single section placement for `ScoreProgram::compile_song`.
#internal(score_compilation)
pub struct SongSection {
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
  root : PatternExpr
}

///|
#internal(score_compilation)
pub fn SongSection::SongSection(
  start~ : @time.Rational,
  end~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  root~ : PatternExpr,
) -> SongSection {
  { start, end, rate, root, }
}

///|
#valtype
priv struct CompiledSection {
  start : @time.Rational
  end : @time.Rational
  rate : @time.Rational
  root : InstructionId
}

///|
priv enum ProgramMode {
  Loop(InstructionId)
  Song(ReadOnlyArray[CompiledSection], @time.Rational, Bool)
}

///|
/// Immutable compiled score bytecode program executed by `ScoreVM`.
#internal(score_compilation)
pub struct ScoreProgram {
  priv instructions : ReadOnlyArray[Instruction]
  priv children : ReadOnlyArray[InstructionId]
  priv weights : ReadOnlyArray[Int32]
  sounds : ReadOnlyArray[@sound.Sound]
  control_keys : ReadOnlyArray[@control.Control]
  buses : ReadOnlyArray[SignalBus]
  atoms : ReadOnlyArray[@identity.SourceAtomId]
  references : ReadOnlyArray[ReferenceAnchor]
  instruction_count : Int32
  /// Static worst-case event density per cycle.
  static_cost_per_cycle : Int64
  priv mode : ProgramMode
}

///|
/// Pre-allocated event slot written by `ScoreVM::query` with zero heap
/// allocations on the hot path.
#internal(score_compilation)
pub struct BufferedEvent {
  priv mut whole : @time.Span
  priv mut part : @time.Span
  priv mut sound : SoundId
  priv mut pitch : Double
  priv mut control_mask : ControlMask
  priv control_values : FixedArray[Double]
  priv mut reversed : Bool
  priv mut atom : AtomId
  priv mut reference_count : Int32
  priv references : FixedArray[AnchorId]
}

///|
#internal(score_compilation)
pub fn BufferedEvent::whole(self : BufferedEvent) -> @time.Span {
  self.whole
}

///|
#internal(score_compilation)
pub fn BufferedEvent::part(self : BufferedEvent) -> @time.Span {
  self.part
}

///|
#internal(score_compilation)
pub fn BufferedEvent::sound_index(self : BufferedEvent) -> Int32 {
  self.sound.0
}

///|
#internal(score_compilation)
pub fn BufferedEvent::pitch(self : BufferedEvent) -> Double {
  self.pitch
}

///|
#internal(score_compilation)
pub fn BufferedEvent::control_mask(self : BufferedEvent) -> UInt32 {
  self.control_mask.0
}

///|
#internal(score_compilation)
pub fn BufferedEvent::control_value(
  self : BufferedEvent,
  slot : Int32,
) -> Double {
  self.control_values[slot]
}

///|
#internal(score_compilation)
pub fn BufferedEvent::is_reversed(self : BufferedEvent) -> Bool {
  self.reversed
}

///|
#internal(score_compilation)
pub fn BufferedEvent::atom_index(self : BufferedEvent) -> Int32 {
  self.atom.0
}

///|
#internal(score_compilation)
pub fn BufferedEvent::reference_count(self : BufferedEvent) -> Int32 {
  self.reference_count
}

///|
#internal(score_compilation)
pub fn BufferedEvent::reference_index(
  self : BufferedEvent,
  index : Int32,
) -> Int32 {
  self.references[index].0
}

///|
fn BufferedEvent::empty() -> BufferedEvent {
  let zero = @time.Span::cycles(0, 0)
  {
    whole: zero,
    part: zero,
    sound: SoundId::none(),
    pitch: 0.0,
    control_mask: ControlMask::empty(),
    control_values: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    reversed: false,
    atom: AtomId::none(),
    reference_count: 0,
    references: FixedArray::make(MAX_VM_REFERENCE_DEPTH, AnchorId::none()),
  }
}

///|
/// Materialized event returned by `BufferedEvent::to_event` / `ScoreVM::events`.
#internal(score_compilation)
pub struct EvaluatedEvent {
  whole : @time.Span
  part : @time.Span
  value : ScoreEvent
  reversed : Bool
  atom : @identity.SourceAtomId?
  references : Array[ReferenceAnchor]
}

///|
/// Materialize this buffered event into an `EvaluatedEvent`. All controls
/// (static, continuous buses, and discrete control patterns) are resolved at
/// `self.part.start`.
#internal(score_compilation)
pub fn BufferedEvent::to_event(
  self : BufferedEvent,
  program : ScoreProgram,
) -> EvaluatedEvent {
  let mut controls = @pattern.ControlMap::empty()
  let mut remaining = self.control_mask
  while !remaining.is_empty() {
    let slot = remaining.first_slot()
    controls = controls.set(
      program.control_keys[slot.0],
      self.control_values[slot.0],
    )
    remaining = remaining.without_lowest()
  }
  let note = @sound.Note(program.sounds[self.sound.0], pitch=self.pitch)
  let atom = if self.atom.is_present() {
    Some(program.atoms[self.atom.0])
  } else {
    None
  }
  let references = Array::makei(self.reference_count, index => {
    program.references[self.references[index].0]
  })
  {
    whole: self.whole,
    part: self.part,
    value: { note, controls, },
    reversed: self.reversed,
    atom,
    references,
  }
}

///|
/// Reusable output buffer for `ScoreVM::query`.
/// `truncated` is set exclusively when `events` capacity is exceeded.
#internal(score_compilation)
pub struct EventBuffer {
  priv events : FixedArray[BufferedEvent]
  priv mut count : Int32
  priv mut truncated : Bool
}

///|
#internal(score_compilation)
pub fn EventBuffer::EventBuffer(capacity~ : Int32 = 256) -> EventBuffer {
  {
    events: FixedArray::makei(capacity, _ => BufferedEvent::empty()),
    count: 0,
    truncated: false,
  }
}

///|
#internal(score_compilation)
pub fn EventBuffer::length(self : EventBuffer) -> Int32 {
  self.count
}

///|
#internal(score_compilation)
pub fn EventBuffer::capacity(self : EventBuffer) -> Int32 {
  self.events.length()
}

///|
#internal(score_compilation)
pub fn EventBuffer::is_truncated(self : EventBuffer) -> Bool {
  self.truncated
}

///|
#internal(score_compilation)
#alias("_[_]")
pub fn EventBuffer::at(self : EventBuffer, index : Int32) -> BufferedEvent {
  self.events[index]
}

///|
/// Unit enum (unboxed integer on Native C) distinguishing control layers.
priv enum ControlLayerKind {
  Static
  Signal
  Pattern
}

///|
/// Unified control operation recorded in exact outer-to-inner nesting order
/// (and reused for `ModulateControl` point-query matches).
#valtype
priv struct ControlLayer {
  kind : ControlLayerKind
  slot : ControlSlot
  bus : BusId
  control_root : InstructionId
  value : Double
  time : Affine
  age : Affine
}

///|
fn ControlLayer::static_value(
  slot : ControlSlot,
  value : Double,
) -> ControlLayer {
  {
    kind: Static,
    slot,
    bus: BusId::none(),
    control_root: InstructionId(0),
    value,
    time: Affine::identity(),
    age: Affine::identity(),
  }
}

///|
fn ControlLayer::signal(
  slot : ControlSlot,
  bus : BusId,
  time : Affine,
  age : Affine,
) -> ControlLayer {
  {
    kind: Signal,
    slot,
    bus,
    control_root: InstructionId(0),
    value: 0.0,
    time,
    age,
  }
}

///|
fn ControlLayer::pattern(
  control_root : InstructionId,
  time : Affine,
  age : Affine,
) -> ControlLayer {
  {
    kind: Pattern,
    slot: ControlSlot::none(),
    bus: BusId::none(),
    control_root,
    value: 0.0,
    time,
    age,
  }
}

///|
#valtype
priv struct SliceContext {
  body : InstructionId
  time : Affine
  age : Affine
  begin_slot : ControlSlot
  end_slot : ControlSlot
}

///|
fn SliceContext::empty() -> SliceContext {
  {
    body: InstructionId(0),
    time: Affine::identity(),
    age: Affine::identity(),
    begin_slot: ControlSlot::none(),
    end_slot: ControlSlot::none(),
  }
}

///|
#valtype
priv struct EvalFrame {
  node : InstructionId
  query : @time.Span
  time : Affine
  age : Affine
  ply : Int32
  ply_reversed : Bool
  controls : TrailRange
  degrades : TrailRange
  voices : TrailRange
  references : TrailRange
  slice : SliceId
  slice_end : Int32
  kind : QueryKind
}

///|
fn EvalFrame::interval(
  node~ : InstructionId,
  during~ : @time.Span,
  time~ : Affine,
  age~ : Affine,
) -> EvalFrame {
  let empty = TrailRange::at(0)
  {
    node,
    query: during,
    time,
    age,
    ply: 1,
    ply_reversed: false,
    controls: empty,
    degrades: empty,
    voices: empty,
    references: empty,
    slice: SliceId::none(),
    slice_end: 0,
    kind: Interval,
  }
}

///|
fn EvalFrame::point(
  node~ : InstructionId,
  at~ : @time.Rational,
  kind~ : QueryKind,
  time~ : Affine,
  age~ : Affine,
  marks~ : TrailMarks,
) -> EvalFrame {
  {
    node,
    query: @time.Span(at, at),
    time,
    age,
    ply: 1,
    ply_reversed: false,
    controls: TrailRange::at(marks.controls),
    degrades: TrailRange::at(marks.degrades),
    voices: TrailRange::at(marks.voices),
    references: TrailRange::at(marks.references),
    slice: SliceId::none(),
    slice_end: marks.slices,
    kind,
  }
}

///|
#valtype
priv struct DegradeLayer {
  seed : Int32
  threshold : UInt64
  time : Affine
  outer_ply : Int32
}

///|
#valtype
priv struct VoiceLayer {
  root : InstructionId
  time : Affine
  outer_ply : Int32
}

///|
#valtype
priv struct SliceBodyEvent {
  sound : SoundId
  pitch : Double
  atom : AtomId
  controls : TrailRange
  references : TrailRange
}

///|
/// Reusable zero-allocation iterative stack VM for executing `ScoreProgram`.
/// All lexical environments and scratch arenas are uniform `Trail[T]` stacks.
#internal(score_compilation)
pub struct ScoreVM {
  priv frames : Trail[EvalFrame]
  priv control_trail : Trail[ControlLayer]
  priv degrade_trail : Trail[DegradeLayer]
  priv voice_trail : Trail[VoiceLayer]
  priv reference_trail : Trail[AnchorId]
  priv slice_trail : Trail[SliceContext]
  priv mut resolved_voice : SoundId
  priv control_matches : Trail[ControlLayer]
  priv pattern_control_values : FixedArray[Double]
  priv slice_body_events : Trail[SliceBodyEvent]
  priv body_control_pool : Trail[ControlLayer]
  priv body_reference_pool : Trail[AnchorId]
  priv mut slice_index_hits : Int32
}

///|
#internal(score_compilation)
pub fn ScoreVM::ScoreVM() -> ScoreVM {
  let empty_frame = EvalFrame::interval(
    node=InstructionId(0),
    during=@time.Span::cycles(0, 0),
    time=Affine::identity(),
    age=Affine::identity(),
  )
  let empty_control = ControlLayer::static_value(ControlSlot::none(), 0.0)
  let empty_degrade : DegradeLayer = {
    seed: 0,
    threshold: 0UL,
    time: Affine::identity(),
    outer_ply: 1,
  }
  let empty_voice : VoiceLayer = {
    root: InstructionId(0),
    time: Affine::identity(),
    outer_ply: 1,
  }
  let empty_body_event : SliceBodyEvent = {
    sound: SoundId::none(),
    pitch: 0.0,
    atom: AtomId::none(),
    controls: TrailRange::at(0),
    references: TrailRange::at(0),
  }
  {
    frames: Trail::make(MAX_VM_FRAMES, empty_frame),
    control_trail: Trail::make(CONTROL_TRAIL_CAPACITY, empty_control),
    degrade_trail: Trail::make(DEGRADE_TRAIL_CAPACITY, empty_degrade),
    voice_trail: Trail::make(VOICE_TRAIL_CAPACITY, empty_voice),
    reference_trail: Trail::make(REFERENCE_TRAIL_CAPACITY, AnchorId::none()),
    slice_trail: Trail::make(SLICE_TRAIL_CAPACITY, SliceContext::empty()),
    resolved_voice: SoundId::none(),
    control_matches: Trail::make(MAX_VM_POINT_MATCHES, empty_control),
    pattern_control_values: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    slice_body_events: Trail::make(MAX_VM_POINT_MATCHES, empty_body_event),
    body_control_pool: Trail::make(BODY_CONTROL_POOL_CAPACITY, empty_control),
    body_reference_pool: Trail::make(
      BODY_REFERENCE_POOL_CAPACITY,
      AnchorId::none(),
    ),
    slice_index_hits: 0,
  }
}
