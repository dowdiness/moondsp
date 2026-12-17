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
pub fn[T] StepCursor::begin_block(self : StepCursor[T]) -> BlockStatus {
  guard self.clock.running else {
    self.read = true
    self.frames = 0
    self.seen_epoch = self.clock.transport_epoch
    return Ready
  }
  if self.seen_epoch != self.clock.transport_epoch {
    self.seen_epoch = self.clock.transport_epoch
    self.read = true
    self.frames = 0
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
pub fn[T] StepCursor::next_step(self : StepCursor[T]) -> NextStep[T] {
  guard self.clock.running && self.seen_epoch == self.clock.transport_epoch else {
    self.read = true
    return { status: Empty, index: 0, offset: 0, payload: None, }
  }
  guard !self.read else {
    return { status: Empty, index: 0, offset: 0, payload: None, }
  }
  let count = self.playing.length()
  let offset = if self.next_step_distance <= 0L {
    0L
  } else {
    ceil_div(self.next_step_distance, self.sample_distance)
  }
  guard offset < self.frames.to_int64() else {
    self.read = true
    return { status: Empty, index: 0, offset: 0, payload: None, }
  }
  let index = self.step
  let payload = self.playing[index]
  self.step = if index + 1 == count { 0 } else { index + 1 }
  self.next_step_distance += self.clock.scale
  { status: Step, index, offset: offset.to_int(), payload, }
}

///|
pub fn[T] StepCursor::next_onset(self : StepCursor[T]) -> NextOnset[T] {
  while self.next_step() is { status: Step, offset, payload, .. } {
    if payload is Some(_) {
      return { offset, payload, }
    }
  }
  { offset: 0, payload: None, }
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
/// Exact fractional progress through the current step, in `[0, 1)`.
pub fn[T] StepCursor::step_phase(self : StepCursor[T]) -> @time.Rational {
  let scale = self.clock.scale
  @time.Rational(self.step_ticks() % scale, scale)
}
