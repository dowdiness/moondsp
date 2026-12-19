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
  priv mut cursor_valid : Bool
  priv mut expected_block_start : Int64
  priv mut cursor_rate : StepRate
  priv mut next_period_index : Int64
  priv mut next_local_k : Int64
  priv mut next_step_index : Int32
  priv mut distance_to_next_step : Int64
  priv mut distance_per_sample : Int64
  /// Block sizes are positive. Zero means there is no block to read.
  priv mut block_frames : Int32
  priv mut seen_epoch : UInt64
  priv mut seen_block_gen : UInt64
}

///|
pub fn[T] Track::Track(
  steps : Steps[T],
  clock : Clock,
  timing~ : Timing = Timing::straight(),
) -> Track[T] {
  let clip = Clip::new(steps)
  let playhead = Playhead::new(clock, clip, timing)
  {
    playhead,
    main: { playhead, clip, },
    borrowed_step: { index: 0, offset: 0, payload: None, },
    cursor_valid: false,
    expected_block_start: 0L,
    cursor_rate: playhead.rate,
    next_period_index: 0L,
    next_local_k: 0L,
    next_step_index: 0,
    distance_to_next_step: 0L,
    distance_per_sample: 1L,
    block_frames: 0,
    seen_epoch: clock.transport_epoch,
    seen_block_gen: clock.block_gen,
  }
}

///|
/// Current micro-timing feel configured on this track.
pub fn[T] Track::timing(self : Track[T]) -> Timing {
  self.playhead.pending_timing
}

///|
/// Update this track's micro-timing feel for the next `begin_block()`.
/// Strictly zero-allocation on both native and WasmGC.
///
/// During continuous playback, the track preserves a monotonic global step
/// cursor so live timing adjustments never re-trigger an already-fired step
/// or drop an upcoming step (a step pulled behind the current block start
/// fires immediately at `offset = 0`). On `stop()`/`start()`, `clock.advance()`,
/// or a `StepRate` change, the cursor re-syncs from the clock.
pub fn[T] Track::set_timing(self : Track[T], timing : Timing) -> Unit {
  self.playhead.pending_timing = timing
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
    self.cursor_valid = false
    self.playhead.clear_min_step()
    self.seen_epoch = clock.transport_epoch
  }
  guard clock.running else { return Ready }
  guard self.block_frames == 0 else { return BlockUnread }
  guard clock.block_frames > 0 && self.seen_block_gen != clock.block_gen else {
    return Ready
  }
  self.playhead.begin_block()
  self.sync_to_clock()
  self.expected_block_start = clock.ticks
  self.block_frames = clock.block_frames
  self.seen_block_gen = clock.block_gen
  Ready
}

///|
/// Find the first boundary for this block. During continuous playback with an
/// unchanged `StepRate`, keep the monotonic global step cursor so live
/// `set_timing()` updates neither duplicate nor drop steps; otherwise re-sync
/// from the clock. Distances are in ticks scaled by the rate's step count.
fn[T] Track::sync_to_clock(self : Track[T]) -> Unit {
  let clock = self.playhead.clock
  let period_ticks = self.playhead.period_ticks
  let steps_per_period = self.playhead.rate.steps.to_int64()
  let loop_length = self.playhead.length.to_int64()
  let swing_scaled = self.playhead.swing_scaled
  let delay_scaled = self.playhead.delay_scaled
  self.distance_per_sample = clock.block_milli * steps_per_period
  if self.cursor_valid &&
    self.cursor_rate == self.playhead.rate &&
    clock.block_start == self.expected_block_start {
    let block_period_index = floor_div(clock.block_start, period_ticks)
    let block_start_scaled = (
        clock.block_start - block_period_index * period_ticks
      ) *
      steps_per_period
    let rel_k = (self.next_period_index - block_period_index) * steps_per_period +
      self.next_local_k
    let fire_scaled = step_fire_rel(
      block_period_index,
      rel_k,
      period_ticks~,
      steps_per_period~,
      swing_scaled~,
      delay_scaled~,
    )
    self.next_step_index = loop_index_of(
      self.next_period_index,
      self.next_local_k,
      steps_per_period,
      loop_length,
    )
    self.distance_to_next_step = fire_scaled - block_start_scaled
    if self.next_period_index > 0L || self.next_local_k > 0L {
      let last_p = if self.next_local_k > 0L {
        self.next_period_index
      } else {
        self.next_period_index - 1L
      }
      let last_k = if self.next_local_k > 0L {
        self.next_local_k - 1L
      } else {
        steps_per_period - 1L
      }
      if !self.playhead.has_min_step ||
        self.playhead.min_epoch != clock.transport_epoch ||
        step_is_before(
          self.playhead.min_period_index,
          self.playhead.min_local_k,
          last_p,
          last_k,
          steps_per_period,
        ) {
        self.playhead.set_min_step(last_p, last_k)
      }
    }
    self.playhead.ratchet_min_step()
    return
  }
  self.playhead.clear_min_step()
  self.cursor_valid = true
  self.cursor_rate = self.playhead.rate
  let previous_sample_width = clock.block_prev_sample_ticks
  let previous_sample_tick = clock.block_start - previous_sample_width
  if previous_sample_tick < 0L {
    self.next_period_index = 0L
    self.next_local_k = 0L
    self.next_step_index = 0
    self.distance_to_next_step = step_fire_rel(
      0L,
      0L,
      period_ticks~,
      steps_per_period~,
      swing_scaled~,
      delay_scaled~,
    )
    self.playhead.ratchet_min_step()
    return
  }
  let mut period_index = floor_div(previous_sample_tick, period_ticks)
  let prev_scaled = (previous_sample_tick - period_index * period_ticks) *
    steps_per_period
  let block_start_scaled = prev_scaled +
    previous_sample_width * steps_per_period
  let mut local_k = floor_div(prev_scaled, period_ticks) - 1L
  if period_index == 0L && local_k < 0L {
    local_k = 0L
  }
  while step_fire_rel(
          period_index,
          local_k,
          period_ticks~,
          steps_per_period~,
          swing_scaled~,
          delay_scaled~,
        ) <=
        prev_scaled {
    local_k += 1L
  }
  let fire_scaled = step_fire_rel(
    period_index,
    local_k,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  while local_k < 0L {
    local_k += steps_per_period
    period_index -= 1L
  }
  while local_k >= steps_per_period {
    local_k -= steps_per_period
    period_index += 1L
  }
  self.next_period_index = period_index
  self.next_local_k = local_k
  self.next_step_index = loop_index_of(
    period_index, local_k, steps_per_period, loop_length,
  )
  self.distance_to_next_step = fire_scaled - block_start_scaled
  self.playhead.ratchet_min_step()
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
  let period_ticks = self.playhead.period_ticks
  let steps_per_period = self.playhead.rate.steps.to_int64()
  let swing_scaled = self.playhead.swing_scaled
  let delay_scaled = self.playhead.delay_scaled
  let cur_fire = step_fire_rel(
    self.next_period_index,
    self.next_local_k,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  let next_k = self.next_local_k + 1L
  let next_fire = step_fire_rel(
    self.next_period_index,
    next_k,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  if next_k >= steps_per_period {
    self.next_local_k = next_k - steps_per_period
    self.next_period_index += 1L
  } else {
    self.next_local_k = next_k
  }
  self.distance_to_next_step += next_fire - cur_fire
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
