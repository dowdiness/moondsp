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
///   `AtomId`, `AnchorId`, `RetriggerId`, `ControlMask`), `#valtype` `Affine` /
///   `TrailRange` / `TrailMarks`, and labeled `Instruction` payloads make every
///   operand self-explanatory and type-safe.
/// - All fixed stack/nesting budgets are statically verified in O(V + E) time
///   over the compiled DAG (`VmCompileError`).
/// - Zero call-stack recursion and zero Native C heap allocations in
///   `ScoreVM::query`.

///|
const MAX_VM_FRAMES : Int32 = 2048

///|
const MAX_VM_CONTROLS : Int32 = 64

///|
const MAX_VM_DEGRADE_DEPTH : Int32 = 64

///|
const MAX_VM_VOICE_DEPTH : Int32 = 64

///|
const MAX_VM_CONTROL_DEPTH : Int32 = 64

///|
const MAX_VM_REFERENCE_DEPTH : Int32 = 64

///|
/// How many changes of the clock can lie between the root and a note or a control.
const MAX_VM_CLOCK_DEPTH : Int32 = 128

///|
const MAX_VM_POINT_MATCHES : Int32 = 64

///|
const CONTROL_TRAIL_CAPACITY : Int32 = 256

///|
const DEGRADE_TRAIL_CAPACITY : Int32 = 128

///|
const VOICE_TRAIL_CAPACITY : Int32 = 128

///|
const REFERENCE_TRAIL_CAPACITY : Int32 = 128

///|
const RETRIGGER_TRAIL_CAPACITY : Int32 = 64

///|
const BODY_CONTROL_POOL_CAPACITY : Int32 = 512

///|
const BODY_REFERENCE_POOL_CAPACITY : Int32 = 256

///|
/// For the way to an event, the one to a body or a control that it asks for, and the one to a
/// voice or a trigger that a body asks for.
const CLOCK_TRAIL_CAPACITY : Int32 = 3 * MAX_VM_CLOCK_DEPTH

///|
const BODY_CLOCK_POOL_CAPACITY : Int32 = MAX_VM_POINT_MATCHES *
  MAX_VM_CLOCK_DEPTH

///|
/// Zero-cost unboxed index newtypes for bytecode and program tables.
priv struct InstructionId(Int32)

///|
fn InstructionId::none() -> InstructionId {
  InstructionId(-1)
}

///|
fn InstructionId::is_present(self : InstructionId) -> Bool {
  self.0 >= 0
}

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
fn ControlSlot::bit(self : ControlSlot) -> UInt64 {
  1UL << self.0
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
priv struct RetriggerId(Int32)

///|
fn RetriggerId::none() -> RetriggerId {
  RetriggerId(-1)
}

///|
fn RetriggerId::is_present(self : RetriggerId) -> Bool {
  self.0 >= 0
}

///|
/// Zero-cost control slot bitset with O(popcount) iteration via `ctz()`.
priv struct ControlMask(UInt64)

///|
fn ControlMask::empty() -> ControlMask {
  ControlMask(0UL)
}

///|
fn ControlMask::single(slot : ControlSlot) -> ControlMask {
  ControlMask(slot.bit())
}

///|
fn ControlMask::has(self : ControlMask, slot : ControlSlot) -> Bool {
  (self.0 & slot.bit()) != 0UL
}

///|
fn ControlMask::insert(self : ControlMask, slot : ControlSlot) -> ControlMask {
  ControlMask(self.0 | slot.bit())
}

///|
fn ControlMask::is_empty(self : ControlMask) -> Bool {
  self.0 == 0UL
}

///|
fn ControlMask::first_slot(self : ControlMask) -> ControlSlot {
  ControlSlot(self.0.ctz())
}

///|
fn ControlMask::without_lowest(self : ControlMask) -> ControlMask {
  ControlMask(self.0 & (self.0 - 1UL))
}

///|
fn ControlMask::union(self : ControlMask, other : ControlMask) -> ControlMask {
  ControlMask(self.0 | other.0)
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
/// Snapshot of all lexical environment trail watermarks for O(1) save/restore.
#valtype
priv struct TrailMarks {
  controls : Int32
  degrades : Int32
  voices : Int32
  references : Int32
  retriggers : Int32
  clocks : Int32
}

///|
/// One way from a clock to that of a child: `branch` of `node`. All of them from the root are
/// recorded, so that a control can be read on its clock at any time.
#valtype
priv struct ClockStep {
  node : InstructionId
  branch : Int32
}

///|
fn ClockStep::none() -> ClockStep {
  { node: InstructionId::none(), branch: 0, }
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
/// Where a child is in `total`: see `@clock_grid.Moment::try_enter_step`.
#valtype
priv struct StepBounds {
  start : Int64
  end : Int64
  total : Int64
  by_cycles : Bool
}

///|
/// Take `moment` to the clock of the child in this step.
fn StepBounds::try_enter(
  self : StepBounds,
  moment : @clock_grid.Moment,
) -> Bool {
  let { start, end, total, by_cycles, } = self
  moment.try_enter_step(start~, end~, total~, by_cycles~)
}

///|
/// Child `index` of those that end at the weights from `weight_start` on.
fn ScoreProgram::weighted_bounds(
  self : ScoreProgram,
  weight_start : Int32,
  index : Int32,
  total : Int32,
  by_cycles~ : Bool,
) -> StepBounds {
  let ends = self.cumulative_weights
  {
    start: if index == 0 {
      0L
    } else {
      ends[weight_start + index - 1].to_int64()
    },
    end: ends[weight_start + index].to_int64(),
    total: total.to_int64(),
    by_cycles,
  }
}

///|
/// One of `total` equal steps of a cycle.
fn StepBounds::equal(index : Int32, total : Int32) -> StepBounds {
  let start = index.to_int64()
  { start, end: start + 1L, total: total.to_int64(), by_cycles: false, }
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
#derive(Eq, Debug)
pub(all) suberror VmCompileError {
  ControlLimitExceeded(Int32)
  DegradeDepthExceeded(Int32)
  VoiceDepthExceeded(Int32)
  ControlDepthExceeded(Int32)
  ReferenceDepthExceeded(Int32)
  StackDepthExceeded(Int32)
  ClockDepthExceeded(Int32)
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
    ControlDepthExceeded(n) =>
      logger.write_string("VM control nesting limit exceeded (\{n})")
    ReferenceDepthExceeded(n) =>
      logger.write_string("VM reference nesting limit exceeded (\{n})")
    StackDepthExceeded(n) =>
      logger.write_string("VM frame stack depth exceeded (\{n})")
    ClockDepthExceeded(n) =>
      logger.write_string("VM clock nesting limit exceeded (\{n})")
  }
}

///|
/// Compiled bytecode instruction executed by `ScoreVM`.
priv enum Instruction {
  Silence
  Play(sound~ : SoundId, pitch~ : Double, atom~ : AtomId)
  Voice(sound~ : SoundId)
  ControlValue(slots~ : ControlMask, value~ : Double)
  ControlSignal(slots~ : ControlMask, bus~ : BusId)
  SliceTrigger(begin~ : Double, end~ : Double)
  Pulse
  Sequence(start~ : Int32, count~ : Int32)
  Weighted(
    start~ : Int32,
    weight_start~ : Int32,
    count~ : Int32,
    total_weight~ : Int32,
  )
  /// The cumulative weights are the whole cycles at which the turns end in each `lap`.
  Turns(start~ : Int32, weight_start~ : Int32, count~ : Int32, lap~ : Int32)
  Stack(start~ : Int32, count~ : Int32)
  Affine(
    child~ : InstructionId,
    factor~ : @time.Rational,
    inverse~ : @time.Rational,
    offset~ : @time.Rational,
  )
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
  Retrigger(
    body~ : InstructionId,
    triggers~ : InstructionId,
    begin_slot~ : ControlSlot,
    end_slot~ : ControlSlot,
  )
  Reference(child~ : InstructionId, anchor~ : AnchorId)
  SetControl(child~ : InstructionId, slots~ : ControlMask, value~ : Double)
  FollowSignal(child~ : InstructionId, slots~ : ControlMask, bus~ : BusId)
  ModulateControl(
    child~ : InstructionId,
    control~ : InstructionId,
    bound_mask~ : ControlMask,
  )
}

///|
/// A continuous or one-shot modulation bus compiled from `SignalShape`.
pub struct SignalBus {
  shape : SignalShape
  low : Double
  high : Double
  rate : @pattern.TimeScale
}

///|
/// Sample this modulation bus at exact musical time `time`.
pub fn SignalBus::sample_at(
  self : SignalBus,
  time : @time.Rational,
  before~ : Bool = false,
) -> Double raise VmQueryError {
  let scaled = time.mul_checked(self.rate.factor) catch {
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
#derive(Eq, Debug)
pub struct ReferenceAnchor {
  node_id : @identity.PatternNodeId
  label : String?
  binding : ReferenceBinding?
}

///|
/// A single section placement for `ScoreProgram::compile_song`.
pub struct SongSection {
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
  priv root : PatternExpr
}

///|
pub fn SongSection::SongSection(
  start~ : @time.Rational,
  end~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  pattern~ : Pattern,
) -> SongSection {
  { start, end, rate, root: pattern.expr(), }
}

///|
#internal(score_compilation)
pub fn SongSection::from_expr(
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
pub struct ScoreProgram {
  priv instructions : ReadOnlyArray[Instruction]
  priv children : ReadOnlyArray[InstructionId]
  priv cumulative_weights : ReadOnlyArray[Int32]
  priv sounds : ReadOnlyArray[@palette.Sound]
  priv control_keys : ReadOnlyArray[@control.Control]
  buses : ReadOnlyArray[SignalBus]
  priv atoms : ReadOnlyArray[@identity.SourceAtomId]
  priv references : ReadOnlyArray[ReferenceAnchor]
  instruction_count : Int32
  /// Static worst-case event density per cycle.
  static_cost_per_cycle : Int64
  priv mode : ProgramMode
}

///|
/// Unboxed per-event header stored contiguously inside `EventBuffer` (SoA).
#valtype
priv struct EventHeader {
  whole : @time.Span
  part : @time.Span
  sound : SoundId
  pitch : Double
  reversed : Bool
  atom : AtomId
  control_mask : ControlMask
  bound_mask : ControlMask
  control_count : Int32
  reference_count : Int32
}

///|
fn EventHeader::empty() -> EventHeader {
  let zero = @time.Span::cycles(0, 0)
  {
    whole: zero,
    part: zero,
    sound: SoundId::none(),
    pitch: 0.0,
    reversed: false,
    atom: AtomId::none(),
    control_mask: ControlMask::empty(),
    bound_mask: ControlMask::empty(),
    control_count: 0,
    reference_count: 0,
  }
}

///|
/// Reusable Structure-of-Arrays output buffer for `ScoreVM::query`.
/// Uses 4 flat contiguous arrays regardless of capacity (zero per-event heap
/// objects). `truncated` is set exclusively when `capacity` is exceeded.
struct EventBuffer {
  headers : FixedArray[EventHeader]
  control_slots : FixedArray[ControlSlot]
  control_values : FixedArray[Double]
  references : FixedArray[AnchorId]
  mut count : Int32
  mut truncated : Bool
}

///|
pub fn EventBuffer::EventBuffer(capacity~ : Int32 = 256) -> EventBuffer {
  let cap = if capacity > 0 { capacity } else { 0 }
  {
    headers: FixedArray::make(cap, EventHeader::empty()),
    control_slots: FixedArray::make(cap * MAX_VM_CONTROLS, ControlSlot::none()),
    control_values: FixedArray::make(cap * MAX_VM_CONTROLS, 0.0),
    references: FixedArray::make(cap * MAX_VM_REFERENCE_DEPTH, AnchorId::none()),
    count: 0,
    truncated: false,
  }
}

///|
pub fn EventBuffer::length(self : EventBuffer) -> Int32 {
  self.count
}

///|
pub fn EventBuffer::capacity(self : EventBuffer) -> Int32 {
  self.headers.length()
}

///|
pub fn EventBuffer::is_truncated(self : EventBuffer) -> Bool {
  self.truncated
}

///|
/// Zero-cost unboxed handle into one event stored inside an `EventBuffer`.
#valtype
struct BufferedEvent {
  buffer : EventBuffer
  index : Int32
}

///|
#alias("_[_]")
pub fn EventBuffer::at(self : EventBuffer, index : Int32) -> BufferedEvent {
  { buffer: self, index, }
}

///|
fn EventBuffer::try_begin_event(
  self : EventBuffer,
  whole~ : @time.Span,
  part~ : @time.Span,
  sound~ : SoundId,
  pitch~ : Double,
  reversed~ : Bool,
  atom~ : AtomId,
) -> Int32 {
  let event_index = self.count
  guard event_index < self.headers.length() else {
    self.truncated = true
    return -1
  }
  self.headers[event_index] = {
    whole,
    part,
    sound,
    pitch,
    reversed,
    atom,
    control_mask: ControlMask::empty(),
    bound_mask: ControlMask::empty(),
    control_count: 0,
    reference_count: 0,
  }
  event_index
}

///|
fn EventBuffer::apply_control(
  self : EventBuffer,
  event_index : Int32,
  program : ScoreProgram,
  slot : ControlSlot,
  value : Double,
) -> Unit {
  let header = self.headers[event_index]
  let control_base = event_index * MAX_VM_CONTROLS
  if program.control_keys[slot.0].nesting() is Multiply {
    if header.control_mask.has(slot) {
      let value_offset = control_base + slot.0
      self.control_values[value_offset] = self.control_values[value_offset] *
        value
    } else {
      self.control_values[control_base + slot.0] = value
      self.control_slots[control_base + header.control_count] = slot
      self.headers[event_index] = {
        ..header,
        control_mask: header.control_mask.insert(slot),
        control_count: header.control_count + 1,
      }
    }
  } else if !header.control_mask.has(slot) {
    self.control_values[control_base + slot.0] = value
    self.control_slots[control_base + header.control_count] = slot
    self.headers[event_index] = {
      ..header,
      control_mask: header.control_mask.insert(slot),
      control_count: header.control_count + 1,
    }
  }
}

///|
fn EventBuffer::mark_bound(
  self : EventBuffer,
  event_index : Int32,
  mask : ControlMask,
) -> Unit {
  if !mask.is_empty() {
    let header = self.headers[event_index]
    self.headers[event_index] = {
      ..header,
      bound_mask: header.bound_mask.union(mask),
    }
  }
}

///|
fn EventBuffer::append_references(
  self : EventBuffer,
  event_index : Int32,
  source : Trail[AnchorId],
  range : TrailRange,
) -> Unit {
  guard !range.is_empty() else { return }
  let header = self.headers[event_index]
  let ref_base = event_index * MAX_VM_REFERENCE_DEPTH
  let mut ref_count = header.reference_count
  for index in range.base..<range.end {
    if ref_count < MAX_VM_REFERENCE_DEPTH {
      self.references[ref_base + ref_count] = source[index]
      ref_count += 1
    }
  }
  self.headers[event_index] = { ..header, reference_count: ref_count, }
}

///|
fn EventBuffer::commit_event(self : EventBuffer) -> Unit {
  self.count += 1
}

///|
pub fn BufferedEvent::whole(self : BufferedEvent) -> @time.Span {
  self.buffer.headers[self.index].whole
}

///|
pub fn BufferedEvent::part(self : BufferedEvent) -> @time.Span {
  self.buffer.headers[self.index].part
}

///|
pub fn BufferedEvent::sound(
  self : BufferedEvent,
  program : ScoreProgram,
) -> @palette.Sound {
  program.sounds[self.buffer.headers[self.index].sound.0]
}

///|
pub fn BufferedEvent::pitch(self : BufferedEvent) -> Double {
  self.buffer.headers[self.index].pitch
}

///|
pub fn BufferedEvent::control_count(self : BufferedEvent) -> Int32 {
  self.buffer.headers[self.index].control_count
}

///|
pub fn BufferedEvent::control_key(
  self : BufferedEvent,
  program : ScoreProgram,
  index : Int32,
) -> @control.Control {
  let slot = self.buffer.control_slots[self.index * MAX_VM_CONTROLS + index]
  program.control_keys[slot.0]
}

///|
pub fn BufferedEvent::control_value(
  self : BufferedEvent,
  index : Int32,
) -> Double {
  let base = self.index * MAX_VM_CONTROLS
  let slot = self.buffer.control_slots[base + index]
  self.buffer.control_values[base + slot.0]
}

///|
pub fn BufferedEvent::is_reversed(self : BufferedEvent) -> Bool {
  self.buffer.headers[self.index].reversed
}

///|
pub fn BufferedEvent::atom(
  self : BufferedEvent,
  program : ScoreProgram,
) -> @identity.SourceAtomId? {
  let atom = self.buffer.headers[self.index].atom
  if atom.is_present() {
    Some(program.atoms[atom.0])
  } else {
    None
  }
}

///|
pub fn BufferedEvent::reference_count(self : BufferedEvent) -> Int32 {
  self.buffer.headers[self.index].reference_count
}

///|
pub fn BufferedEvent::reference(
  self : BufferedEvent,
  program : ScoreProgram,
  index : Int32,
) -> ReferenceAnchor {
  let anchor = self.buffer.references[self.index * MAX_VM_REFERENCE_DEPTH +
    index]
  program.references[anchor.0]
}

///|
/// Materialized event returned by `BufferedEvent::to_event` / `ScoreVM::events`.
#derive(Eq, Debug)
pub struct EvaluatedEvent {
  whole : @time.Span
  part : @time.Span
  value : ScoreEvent
  bound_controls : Array[@control.Control]
  reversed : Bool
  atom : @identity.SourceAtomId?
  references : Array[ReferenceAnchor]
}

///|
/// Materialize this buffered event into an `EvaluatedEvent`. All controls
/// (static, continuous buses, and discrete control patterns) are resolved at
/// `self.part.start`.
pub fn BufferedEvent::to_event(
  self : BufferedEvent,
  program : ScoreProgram,
) -> EvaluatedEvent {
  let header = self.buffer.headers[self.index]
  let controls = if header.control_count == 0 {
    @pattern.ControlMap::empty()
  } else {
    let control_base = self.index * MAX_VM_CONTROLS
    @pattern.ControlMap::from_iter(
      (0)
      .until(header.control_count)
      .map(index => {
        let slot = self.buffer.control_slots[control_base + index]
        (
          program.control_keys[slot.0],
          self.buffer.control_values[control_base + slot.0],
        )
      }),
    )
  }
  let note = @palette.Note(program.sounds[header.sound.0], pitch=header.pitch)
  let atom = if header.atom.is_present() {
    Some(program.atoms[header.atom.0])
  } else {
    None
  }
  let references = if header.reference_count == 0 {
    []
  } else {
    let ref_base = self.index * MAX_VM_REFERENCE_DEPTH
    Array::makei(header.reference_count, index => {
      program.references[self.buffer.references[ref_base + index].0]
    })
  }
  let bound_controls : Array[@control.Control] = []
  let mut mask = header.control_mask.union(header.bound_mask)
  while !mask.is_empty() {
    let slot = mask.first_slot()
    bound_controls.push(program.control_keys[slot.0])
    mask = mask.without_lowest()
  }
  {
    whole: header.whole,
    part: header.part,
    value: { note, controls, },
    bound_controls,
    reversed: header.reversed,
    atom,
    references,
  }
}

///|
/// Unit enum (unboxed integer on Native C) distinguishing control layers.
priv enum ControlLayerKind {
  Static
  Signal
  Pattern
}

///|
/// Unified control operation recorded in exact outer-to-inner nesting order.
#valtype
priv struct ControlLayer {
  kind : ControlLayerKind
  slots : ControlMask
  bus : BusId
  control_root : InstructionId
  value : Double
  clocks : TrailRange
}

///|
fn ControlLayer::static_value(
  slots : ControlMask,
  value : Double,
  clocks : TrailRange,
) -> ControlLayer {
  {
    kind: Static,
    slots,
    bus: BusId::none(),
    control_root: InstructionId(0),
    value,
    clocks,
  }
}

///|
fn ControlLayer::signal(
  slots : ControlMask,
  bus : BusId,
  clocks : TrailRange,
) -> ControlLayer {
  {
    kind: Signal,
    slots,
    bus,
    control_root: InstructionId(0),
    value: 0.0,
    clocks,
  }
}

///|
fn ControlLayer::pattern(
  control_root : InstructionId,
  slots : ControlMask,
  clocks : TrailRange,
) -> ControlLayer {
  {
    kind: Pattern,
    slots,
    bus: BusId::none(),
    control_root,
    value: 0.0,
    clocks,
  }
}

///|
/// What a control pattern gives to `slots` at the point that is asked for.
#valtype
priv struct ControlMatch {
  slots : ControlMask
  value : Double
}

///|
#valtype
priv struct RetriggerContext {
  body : InstructionId
  time : Affine
  clocks : TrailRange
  begin_slot : ControlSlot
  end_slot : ControlSlot
  outer_ply : Int32
}

///|
fn RetriggerContext::empty() -> RetriggerContext {
  {
    body: InstructionId(0),
    time: Affine::identity(),
    clocks: TrailRange::at(0),
    begin_slot: ControlSlot::none(),
    end_slot: ControlSlot::none(),
    outer_ply: 1,
  }
}

///|
#valtype
priv struct EvalFrame {
  node : InstructionId
  /// How its clock was reached, until it is on the trail.
  entered : ClockStep
  query : @time.Span
  time : Affine
  ply : Int32
  ply_reversed : Bool
  controls : TrailRange
  degrades : TrailRange
  voices : TrailRange
  references : TrailRange
  clocks : TrailRange
  retrigger : RetriggerId
  retrigger_end : Int32
  kind : QueryKind
}

///|
fn EvalFrame::interval(
  node~ : InstructionId,
  during~ : @time.Span,
  time~ : Affine,
) -> EvalFrame {
  let empty = TrailRange::at(0)
  {
    node,
    entered: ClockStep::none(),
    query: during,
    time,
    ply: 1,
    ply_reversed: false,
    controls: empty,
    degrades: empty,
    voices: empty,
    references: empty,
    clocks: empty,
    retrigger: RetriggerId::none(),
    retrigger_end: 0,
    kind: Interval,
  }
}

///|
fn EvalFrame::point(
  node~ : InstructionId,
  at~ : @time.Rational,
  kind~ : QueryKind,
  time~ : Affine,
  clocks~ : TrailRange,
  marks~ : TrailMarks,
) -> EvalFrame {
  {
    node,
    entered: ClockStep::none(),
    query: @time.Span(at, at),
    time,
    ply: 1,
    ply_reversed: false,
    controls: TrailRange::at(marks.controls),
    degrades: TrailRange::at(marks.degrades),
    voices: TrailRange::at(marks.voices),
    references: TrailRange::at(marks.references),
    clocks,
    retrigger: RetriggerId::none(),
    retrigger_end: marks.retriggers,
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
priv struct RetriggerBodyEvent {
  sound : SoundId
  pitch : Double
  atom : AtomId
  controls : TrailRange
  references : TrailRange
}

///|
#valtype
priv struct RetriggerPoint {
  whole : @time.Span
  begin : Double
  end : Double
}

///|
fn RetriggerPoint::empty() -> RetriggerPoint {
  {
    whole: @time.Span(@time.Rational::zero(), @time.Rational::zero()),
    begin: 0.0,
    end: 0.0,
  }
}

///|
/// Reusable zero-allocation iterative stack VM for executing `ScoreProgram`.
/// All lexical environments and scratch arenas are uniform `Trail[T]` stacks.
struct ScoreVM {
  frames : Trail[EvalFrame]
  control_trail : Trail[ControlLayer]
  degrade_trail : Trail[DegradeLayer]
  voice_trail : Trail[VoiceLayer]
  reference_trail : Trail[AnchorId]
  clock_trail : Trail[ClockStep]
  /// The clock of the root, which a control is read on at `sampled_at`.
  mut root_time : Affine
  mut sampled_at : @time.Rational
  moment : @clock_grid.Moment
  retrigger_trail : Trail[RetriggerContext]
  mut resolved_voice : SoundId
  control_matches : Trail[ControlMatch]
  pattern_control_values : FixedArray[Double]
  retrigger_body_events : Trail[RetriggerBodyEvent]
  body_control_pool : Trail[ControlLayer]
  body_reference_pool : Trail[AnchorId]
  body_clock_pool : Trail[ClockStep]
  retrigger_points : Trail[RetriggerPoint]
  mut events_buffer : EventBuffer?
}

///|
pub fn ScoreVM::ScoreVM() -> ScoreVM {
  let empty_frame = EvalFrame::interval(
    node=InstructionId(0),
    during=@time.Span::cycles(0, 0),
    time=Affine::identity(),
  )
  let empty_control = ControlLayer::static_value(
    ControlMask::empty(),
    0.0,
    TrailRange::at(0),
  )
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
  let empty_body_event : RetriggerBodyEvent = {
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
    clock_trail: Trail::make(CLOCK_TRAIL_CAPACITY, ClockStep::none()),
    root_time: Affine::identity(),
    sampled_at: @time.Rational::zero(),
    moment: @clock_grid.Moment(),
    retrigger_trail: Trail::make(
      RETRIGGER_TRAIL_CAPACITY,
      RetriggerContext::empty(),
    ),
    resolved_voice: SoundId::none(),
    control_matches: Trail::make(MAX_VM_POINT_MATCHES, {
      slots: ControlMask::empty(),
      value: 0.0,
    }),
    pattern_control_values: FixedArray::make(MAX_VM_CONTROLS, 0.0),
    retrigger_body_events: Trail::make(MAX_VM_POINT_MATCHES, empty_body_event),
    body_control_pool: Trail::make(BODY_CONTROL_POOL_CAPACITY, empty_control),
    body_reference_pool: Trail::make(
      BODY_REFERENCE_POOL_CAPACITY,
      AnchorId::none(),
    ),
    body_clock_pool: Trail::make(BODY_CLOCK_POOL_CAPACITY, ClockStep::none()),
    retrigger_points: Trail::make(
      MAX_VM_POINT_MATCHES * 4,
      RetriggerPoint::empty(),
    ),
    events_buffer: None,
  }
}
