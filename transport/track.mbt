///|
/// Outcome of starting a block on a `Track` or `Sequencer`.
#derive(Eq, Debug)
pub(all) enum BlockStatus {
  Ready
  BlockUnread
  ClockExhausted
}

///|
pub extend BlockStatus with Eq::{not_equal, equal}

///|
pub extend BlockStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Whether the caller can read onsets or steps.
pub fn BlockStatus::is_ready(self : BlockStatus) -> Bool {
  self is Ready
}

///|
/// A track reads one editable pattern at a time on a shared clock.
/// Each track has its own playhead and its own snapshot of the current block.
pub struct Track[T] {
  playhead : Playhead[T]
  /// The original pattern. Call main.play() to return to it after a fill.
  main : Cue[T]
  priv borrowed_step : StepView[T]
  priv mut next_step_index : Int32
  priv mut distance_to_next_step : Int64
  priv mut distance_per_sample : Int64
  /// Block sizes are positive. Zero means there is no block to read.
  priv mut block_frames : Int32
  priv mut seen_epoch : UInt64
  priv mut seen_block_gen : UInt64
}

///|
pub fn[T] Track::Track(steps : Steps[T], clock : Clock) -> Track[T] {
  let clip = Clip::new(steps)
  let playhead = Playhead::new(clock, clip)
  {
    playhead,
    main: { playhead, clip, },
    borrowed_step: { index: 0, offset: 0, payload: None, },
    next_step_index: 0,
    distance_to_next_step: 0L,
    distance_per_sample: 1L,
    block_frames: 0,
    seen_epoch: clock.transport_epoch,
    seen_block_gen: clock.block_gen,
  }
}

///|
/// A pattern bound to one track. Keep the cue to play it more than once.
pub struct Cue[T] {
  priv playhead : Playhead[T]
  priv clip : Clip[T]
}

///|
/// Allocate the playback storage for another pattern during setup.
/// The pattern can have a different length, capacity and rate.
pub fn[T] Track::cue(self : Track[T], steps : Steps[T]) -> Cue[T] {
  { playhead: self.playhead, clip: Clip::new(steps), }
}

///|
/// Select this pattern for the next fresh block, keeping the clock phase.
pub fn[T] Cue::play(self : Cue[T]) -> Unit {
  self.playhead.selected = self.clip
}

///|
fn[T] Track::can_begin_block(self : Track[T]) -> Bool {
  self.block_frames == 0 ||
  self.seen_epoch != self.playhead.clock.transport_epoch
}

///|
fn[T] Track::close_block(self : Track[T]) -> Unit {
  self.borrowed_step.payload = None
  self.block_frames = 0
}

///|
/// Apply the selected loop and its edits only once per running clock block.
pub fn[T] Track::begin_block(self : Track[T]) -> BlockStatus {
  let clock = self.playhead.clock
  if !clock.running || self.seen_epoch != clock.transport_epoch {
    self.close_block()
    self.seen_epoch = clock.transport_epoch
  }
  guard clock.running else { return Ready }
  guard self.block_frames == 0 else { return BlockUnread }
  guard clock.block_frames > 0 && self.seen_block_gen != clock.block_gen else {
    return Ready
  }
  self.playhead.begin_block()
  self.sync_to_clock()
  self.block_frames = clock.block_frames
  self.seen_block_gen = clock.block_gen
  Ready
}

///|
/// Find the first boundary after the previous sample, which may have
/// used a different tempo. At startup that sample is at tick -1.
/// Distances are in ticks scaled by the new rate's step count.
fn[T] Track::sync_to_clock(self : Track[T]) -> Unit {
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
  self.next_step_index = following_step(previous_step, self.playhead.length)
  self.distance_to_next_step = period_ticks -
    phase_numerator -
    previous_sample_width * steps_per_period
  self.distance_per_sample = clock.block_milli * steps_per_period
}

///|
/// Move to one boundary and fill the reusable view, including rests.
fn[T] Track::read_step(self : Track[T]) -> Bool {
  guard self.block_frames > 0 else { return false }
  let clock = self.playhead.clock
  guard clock.running && self.seen_epoch == clock.transport_epoch else {
    self.close_block()
    return false
  }
  // Only boundaries at or before the last sample can play in this block.
  // Check the distance first so empty blocks skip the division.
  let last_sample_distance = (self.block_frames - 1).to_int64() *
    self.distance_per_sample
  guard self.distance_to_next_step <= last_sample_distance else {
    self.close_block()
    return false
  }
  let offset = if self.distance_to_next_step <= 0L {
    0L
  } else {
    ceil_div(self.distance_to_next_step, self.distance_per_sample)
  }
  // Several boundaries can land on one sample. Advance one at a time.
  let index = self.next_step_index
  let step = self.borrowed_step
  step.index = index
  step.offset = offset.to_int()
  step.payload = self.playhead.slots[index]
  self.next_step_index = following_step(index, self.playhead.length)
  self.distance_to_next_step += self.playhead.period_ticks
  true
}

///|
/// Read a boundary into the track's reusable view. A rest returns
/// `Some(view)` with an empty payload. Only the end of a block returns
/// `None`. All three reading methods advance the same track.
pub fn[T] Track::borrow_next_step(self : Track[T]) -> StepView[T]? {
  guard self.read_step() else { return None }
  Some(self.borrowed_step)
}

///|
/// Read a step you can keep, including rests. For a WasmGC audio callback,
/// use `borrow_next_step()` to avoid allocating a result.
pub fn[T] Track::next_step(self : Track[T]) -> NextStep[T] {
  guard self.read_step() else { return End }
  self.borrowed_step.snapshot()
}

///|
/// Read the next hit as `Step(payload=Some(hit), ..)` or return `End`.
/// Like `next_step()`, this returns a value you can keep.
pub fn[T] Track::next_onset(self : Track[T]) -> NextStep[T] {
  while self.read_step() {
    let step = self.borrowed_step
    guard step.payload is Some(_) else { continue }
    return step.snapshot()
  }
  End
}
