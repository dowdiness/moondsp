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
  playhead : Playhead[T]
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
    playhead: Playhead::new(clock, steps),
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
  self.playhead.selected = steps
}

///|
fn[T] StepCursor::is_ready_for_block(self : StepCursor[T]) -> Bool {
  self.read || self.seen_epoch != self.playhead.clock.transport_epoch
}

///|
pub fn[T] StepCursor::begin_block(self : StepCursor[T]) -> BlockStatus {
  guard self.playhead.clock.running else {
    self.read = true
    self.frames = 0
    self.seen_epoch = self.playhead.clock.transport_epoch
    return Ready
  }
  if self.seen_epoch != self.playhead.clock.transport_epoch {
    self.seen_epoch = self.playhead.clock.transport_epoch
    self.read = true
    self.frames = 0
  }
  guard self.read else { return OnsetsUnread }
  guard self.playhead.clock.block_frames > 0 &&
    self.seen_block_gen != self.playhead.clock.block_gen else {
    return Ready
  }
  self.playhead.begin_block()
  self.sync_to_clock()
  self.frames = self.playhead.clock.block_frames
  self.seen_block_gen = self.playhead.clock.block_gen
  self.read = false
  Ready
}

///|
/// Find the first boundary after the previous sample, which may have
/// used a different tempo. At startup that sample is at tick -1.
/// Distances are in ticks scaled by the new rate's step count.
fn[T] StepCursor::sync_to_clock(self : StepCursor[T]) -> Unit {
  let clock = self.playhead.clock
  let previous_sample_width = clock.block_prev_sample_ticks
  let previous_sample_tick = clock.block_start - previous_sample_width
  let period_ticks = self.playhead.period_ticks
  let steps_per_period = self.playhead.rate.steps.to_int64()
  let loop_length = self.playhead.length.to_int64()
  let previous_step = step_index_at(
    previous_sample_tick,
    period_ticks~,
    steps_per_period~,
    loop_length~,
  )
  let phase_numerator = phase_numerator_at(
    previous_sample_tick,
    period_ticks~,
    steps_per_period~,
  )
  self.step = following_step(previous_step, self.playhead.length)
  self.next_step_distance = period_ticks -
    phase_numerator -
    previous_sample_width * steps_per_period
  self.sample_distance = clock.block_milli * steps_per_period
}

///|
pub fn[T] StepCursor::next_step(self : StepCursor[T]) -> NextStep[T] {
  guard self.playhead.clock.running &&
    self.seen_epoch == self.playhead.clock.transport_epoch else {
    self.read = true
    return { status: Empty, index: 0, offset: 0, payload: None, }
  }
  guard !self.read else {
    return { status: Empty, index: 0, offset: 0, payload: None, }
  }
  let count = self.playhead.length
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
  let payload = self.playhead.slots[index]
  self.step = following_step(index, count)
  self.next_step_distance += self.playhead.period_ticks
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
pub fn[T] StepCursor::current_step(self : StepCursor[T]) -> Int32 {
  self.playhead.index()
}

///|
pub fn[T] StepCursor::step_phase(self : StepCursor[T]) -> @time.Rational {
  self.playhead.phase()
}
