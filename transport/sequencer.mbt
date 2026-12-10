///|
pub const MAX_STEPS : Int32 = 65536

///|
/// Outcome of preparing a `StepCursor` or `Sequencer` for the next audio block.
#derive(Eq, Debug)
pub(all) enum BlockStatus {
  Ready
  OnsetsUnread
  ClockExhausted
}

///|
pub extend BlockStatus with Eq::{not_equal, equal}

///|
pub extend BlockStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Whether the block was prepared and is ready to drain onsets or steps.
pub fn BlockStatus::is_ready(self : BlockStatus) -> Bool {
  self is Ready
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidStepCount

///|
pub extend InvalidStepCount with Eq::{not_equal, equal}

///|
pub extend InvalidStepCount with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) suberror StepLayoutError {
  InvalidCycleCount(Int32)
  InvalidSubdivision(Int32)
  InvalidSlotCount(Int32)
  UnevenSlotCount(Int32, Int32)
  SlotLimitExceeded(Int64, Int32)
}

///|
pub extend StepLayoutError with Eq::{not_equal, equal}

///|
pub extend StepLayoutError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The validated shape of a table of evenly spaced slots across whole cycles.
pub struct StepLayout {
  cycles : @time.CycleCount
  steps_per_cycle : Int32
}

///|
/// Validate the shape before reserving any storage. A consumer may impose a
/// lower slot limit than the transport's.
pub fn StepLayout::StepLayout(
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
  max_slots~ : Int32 = MAX_STEPS,
) -> StepLayout raise StepLayoutError {
  let cycle_count = parse_layout_cycles(cycles)
  guard steps_per_cycle > 0 else { raise InvalidSubdivision(steps_per_cycle) }
  step_layout(cycle_count, steps_per_cycle, max_slots)
}

///|
fn parse_layout_cycles(
  cycles : Int32,
) -> @time.CycleCount raise StepLayoutError {
  @time.CycleCount(cycles) catch {
    @time.NonPositiveCycleCount => raise InvalidCycleCount(cycles)
  }
}

///|
fn step_layout(
  cycles : @time.CycleCount,
  steps_per_cycle : Int32,
  max_slots : Int32,
) -> StepLayout raise StepLayoutError {
  let limit = max_slots.min(MAX_STEPS)
  let count = cycles.count().to_int64() * steps_per_cycle.to_int64()
  guard count <= limit.to_int64() else { raise SlotLimitExceeded(count, limit) }
  { cycles, steps_per_cycle, }
}

///|
/// Split an existing table length into equally sized cycles.
pub fn StepLayout::from_slots(
  slot_count : Int32,
  cycles~ : Int32,
  max_slots~ : Int32 = MAX_STEPS,
) -> StepLayout raise StepLayoutError {
  let cycle_count = parse_layout_cycles(cycles)
  let cycles = cycle_count.count()
  guard slot_count > 0 else { raise InvalidSlotCount(slot_count) }
  guard slot_count % cycles == 0 else {
    raise UnevenSlotCount(slot_count, cycles)
  }
  step_layout(cycle_count, slot_count / cycles, max_slots)
}

///|
pub fn StepLayout::slot_count(self : StepLayout) -> Int32 {
  self.cycles.count() * self.steps_per_cycle
}

///|
pub struct Steps[T] {
  priv authored : FixedArray[T?]
  priv published : FixedArray[T?]
  priv cycles : Int32
  priv steps_per_cycle : Int32
  priv mut dirty_min : Int32
  priv mut dirty_max : Int32
}

///|
/// Spread the table over `cycles` clock cycles, with the same number of
/// evenly spaced steps in each.
pub fn[T] Steps::Steps(
  steps : ArrayView[T?],
  cycles~ : Int32,
) -> Steps[T] raise InvalidStepCount {
  let layout = StepLayout::from_slots(steps.length(), cycles~) catch {
    _ => raise InvalidStepCount
  }
  Steps::from_layout(layout, i => steps[i])
}

///|
/// Initialize one payload per slot of an already validated layout.
pub fn[T] Steps::from_layout(
  layout : StepLayout,
  at : (Int32) -> T?,
) -> Steps[T] {
  let authored = FixedArray::makei(layout.slot_count(), at)
  {
    authored,
    published: authored.copy(),
    cycles: layout.cycles.count(),
    steps_per_cycle: layout.steps_per_cycle,
    dirty_min: 1,
    dirty_max: 0,
  }
}

///|
pub fn[T] Steps::length(self : Steps[T]) -> Int32 {
  self.authored.length()
}

///|
#alias("_[_]")
pub fn[T] Steps::at(self : Steps[T], index : Int32) -> T? {
  self.authored[index]
}

///|
#alias("_[_]=_")
pub fn[T] Steps::set(self : Steps[T], index : Int32, step : T?) -> Unit {
  self.authored[index] = step
  if self.dirty_min > self.dirty_max {
    self.dirty_min = index
    self.dirty_max = index
  } else {
    if index < self.dirty_min {
      self.dirty_min = index
    }
    if index > self.dirty_max {
      self.dirty_max = index
    }
  }
}

///|
pub fn[T] Steps::iter2(self : Steps[T]) -> Iter2[Int32, T?] {
  self.authored.iter2()
}

///|
fn[T] Steps::publish(self : Steps[T]) -> FixedArray[T?] {
  if self.dirty_min <= self.dirty_max {
    for i in self.dirty_min..<=self.dirty_max {
      self.published[i] = self.authored[i]
    }
    self.dirty_min = 1
    self.dirty_max = 0
  }
  self.published
}

///|
/// First table index in this clock cycle. At start, the last played sample
/// is treated as belonging to cycle -1, just before the first loop.
fn cycle_base(cycle : Int64, cycles : Int32, steps_per_cycle : Int32) -> Int32 {
  let cycles = cycles.to_int64()
  let index = cycle % cycles
  (if index < 0L { index + cycles } else { index }).to_int() * steps_per_cycle
}

///|
pub struct StepCursor[T] {
  priv clock : Clock
  priv mut next : Steps[T]
  priv mut playing : FixedArray[T?]
  priv mut playing_cycles : Int32
  priv mut playing_steps_per_cycle : Int32
  priv mut step : Int32
  priv mut next_step_distance : Int64
  priv mut frames : Int32
  priv mut sample_distance : Int64
  priv mut offset : Int32
  priv mut last_payload : T?
  priv mut read : Bool
  priv mut seen_epoch : UInt64
  priv mut seen_block_gen : UInt64
}

///|
pub fn[T] StepCursor::StepCursor(
  steps : Steps[T],
  clock : Clock,
) -> StepCursor[T] {
  {
    clock,
    next: steps,
    playing: steps.published,
    playing_cycles: steps.cycles,
    playing_steps_per_cycle: steps.steps_per_cycle,
    step: 0,
    next_step_distance: 0L,
    frames: 0,
    sample_distance: 1L,
    offset: 0,
    last_payload: None,
    read: true,
    seen_epoch: clock.transport_epoch,
    seen_block_gen: clock.block_gen,
  }
}

///|
pub fn[T] StepCursor::play(self : StepCursor[T], steps : Steps[T]) -> Unit {
  self.next = steps
}

///|
fn[T] StepCursor::is_ready_for_block(self : StepCursor[T]) -> Bool {
  self.read || self.seen_epoch != self.clock.transport_epoch
}

///|
fn floor_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator < 0L {
    quotient - 1L
  } else {
    quotient
  }
}

///|
pub fn[T] StepCursor::begin_block(self : StepCursor[T]) -> BlockStatus {
  guard self.clock.running else {
    self.read = true
    self.frames = 0
    self.offset = 0
    self.last_payload = None
    self.seen_epoch = self.clock.transport_epoch
    return Ready
  }
  if self.seen_epoch != self.clock.transport_epoch {
    self.seen_epoch = self.clock.transport_epoch
    self.read = true
    self.frames = 0
    self.offset = 0
    self.last_payload = None
  }
  guard self.read else { return OnsetsUnread }
  guard self.clock.block_frames > 0 &&
    self.seen_block_gen != self.clock.block_gen else {
    return Ready
  }
  self.playing = self.next.publish()
  self.playing_cycles = self.next.cycles
  self.playing_steps_per_cycle = self.next.steps_per_cycle
  // Use the subdivisions of one clock cycle for tick math. The table may
  // span many cycles, but its full loop length never multiplies tick distances.
  let count = self.playing_steps_per_cycle.to_int64()
  let scale = self.clock.scale
  let start = self.clock.block_start
  let milli = self.clock.block_milli
  let played = start - self.clock.block_prev_sample_ticks
  let cycle = floor_div(played, scale)
  let next = (played - cycle * scale) * count / scale + 1L
  let base = if self.playing_cycles == 1 {
    0
  } else {
    cycle_base(cycle, self.playing_cycles, self.playing_steps_per_cycle)
  }
  let index = base + next.to_int()
  self.step = if index == self.playing.length() { 0 } else { index }
  self.next_step_distance = next * scale - (start - cycle * scale) * count
  self.sample_distance = milli * count
  self.frames = self.clock.block_frames
  self.seen_block_gen = self.clock.block_gen
  self.read = false
  Ready
}

///|
pub fn[T] StepCursor::next_step(self : StepCursor[T]) -> Int32? {
  guard self.clock.running && self.seen_epoch == self.clock.transport_epoch else {
    self.read = true
    return None
  }
  guard !self.read else { return None }
  let count = self.playing.length()
  let offset = if self.next_step_distance <= 0L {
    0L
  } else {
    ceil_div(self.next_step_distance, self.sample_distance)
  }
  guard offset < self.frames.to_int64() else {
    self.read = true
    return None
  }
  let index = self.step
  self.last_payload = self.playing[index]
  self.offset = offset.to_int()
  self.step = if index + 1 == count { 0 } else { index + 1 }
  self.next_step_distance += self.clock.scale
  Some(index)
}

///|
pub fn[T] StepCursor::step_offset(self : StepCursor[T]) -> Int32 {
  self.offset
}

///|
pub fn[T] StepCursor::step_payload(self : StepCursor[T]) -> T? {
  self.last_payload
}

///|
pub fn[T] StepCursor::next_onset(self : StepCursor[T]) -> T? {
  while self.next_step() is Some(_) {
    if self.last_payload is Some(_) {
      return self.last_payload
    }
  }
  None
}

///|
pub fn[T] StepCursor::onset_offset(self : StepCursor[T]) -> Int32 {
  self.offset
}

///|
fn[T] StepCursor::step_ticks(self : StepCursor[T]) -> Int64 {
  let count = self.playing_steps_per_cycle.to_int64()
  self.clock.ticks % self.clock.scale * count
}

///|
pub fn[T] StepCursor::current_step(self : StepCursor[T]) -> Int32 {
  let scale = self.clock.scale
  let step = (self.step_ticks() / scale).to_int()
  if self.playing_cycles == 1 {
    step
  } else {
    cycle_base(
      self.clock.ticks / scale,
      self.playing_cycles,
      self.playing_steps_per_cycle,
    ) +
    step
  }
}

///|
pub fn[T] StepCursor::step_phase_num(self : StepCursor[T]) -> Int64 {
  let scale = self.clock.scale
  let remainder = self.step_ticks() % scale
  remainder / gcd(remainder, scale)
}

///|
pub fn[T] StepCursor::step_phase_den(self : StepCursor[T]) -> Int64 {
  let scale = self.clock.scale
  let remainder = self.step_ticks() % scale
  scale / gcd(remainder, scale)
}

///|
pub fn[T] StepCursor::step_phase(self : StepCursor[T]) -> Double {
  let scale = self.clock.scale
  (self.step_ticks() % scale).to_double() / scale.to_double()
}

///|
pub struct Sequencer[T] {
  priv clock : Clock
  priv cursor : StepCursor[T]
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Steps[T],
  tempo : Tempo,
  sample_rate~ : SampleRate,
) -> Sequencer[T] {
  let clock = Clock::at_start(tempo, sample_rate)
  { clock, cursor: StepCursor::StepCursor(steps, clock), }
}

///|
pub fn[T] Sequencer::start(self : Sequencer[T]) -> Unit {
  self.clock.start()
}

///|
pub fn[T] Sequencer::stop(self : Sequencer[T]) -> Unit {
  self.clock.stop()
}

///|
pub fn[T] Sequencer::set_tempo(self : Sequencer[T], tempo : Tempo) -> Unit {
  self.clock.set_tempo(tempo)
}

///|
pub fn[T] Sequencer::play(self : Sequencer[T], steps : Steps[T]) -> Unit {
  self.cursor.play(steps)
}

///|
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> BlockStatus {
  guard self.clock.running else { return Ready }
  guard self.cursor.is_ready_for_block() else { return OnsetsUnread }
  guard self.clock.begin_block(frames) is Completed else {
    return ClockExhausted
  }
  self.cursor.begin_block()
}

///|
pub fn[T] Sequencer::next_step(self : Sequencer[T]) -> Int32? {
  self.cursor.next_step()
}

///|
pub fn[T] Sequencer::step_offset(self : Sequencer[T]) -> Int32 {
  self.cursor.step_offset()
}

///|
pub fn[T] Sequencer::step_payload(self : Sequencer[T]) -> T? {
  self.cursor.step_payload()
}

///|
pub fn[T] Sequencer::next_onset(self : Sequencer[T]) -> T? {
  self.cursor.next_onset()
}

///|
pub fn[T] Sequencer::onset_offset(self : Sequencer[T]) -> Int32 {
  self.cursor.onset_offset()
}

///|
pub fn[T] Sequencer::current_step(self : Sequencer[T]) -> Int32 {
  self.cursor.current_step()
}

///|
pub fn[T] Sequencer::step_phase_num(self : Sequencer[T]) -> Int64 {
  self.cursor.step_phase_num()
}

///|
pub fn[T] Sequencer::step_phase_den(self : Sequencer[T]) -> Int64 {
  self.cursor.step_phase_den()
}

///|
pub fn[T] Sequencer::step_phase(self : Sequencer[T]) -> Double {
  self.cursor.step_phase()
}
