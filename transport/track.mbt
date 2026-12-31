///|
/// A track reads one editable pattern at a time on a shared clock.
/// It takes pending edits, the selected cue and the timing at its first read of
/// a block, and its playhead describes the last block it read.
pub struct Track[T] {
  playhead : Playhead[T]
  /// The original pattern. Call main.play() to return to it after a fill.
  main : Cue[T]
  /// The one view every read returns.
  priv view : StepView[T]
  /// The clock's count of blocks when this track last opened one.
  priv mut opened : UInt64
  /// The end of that block once none of its steps is left to read, or -1
  /// while some are. The cursor below is kept only for a block that starts at
  /// this tick.
  priv mut read_to : Int64
  priv mut next_period_index : Int64
  priv mut next_local_k : Int64
  priv mut next_step_index : Int32
  priv mut distance_to_next_step : Int64
  priv mut distance_per_sample : Int64
  priv mut seen_epoch : UInt64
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
    view: { index: 0, offset: 0, payload: None, },
    opened: 0UL,
    read_to: -1L,
    next_period_index: 0L,
    next_local_k: 0L,
    next_step_index: 0,
    distance_to_next_step: 0L,
    distance_per_sample: 1L,
    seen_epoch: clock.transport_epoch,
  }
}

///|
/// Current micro-timing feel configured on this track.
pub fn[T] Track::timing(self : Track[T]) -> Timing {
  self.playhead.pending_timing
}

///|
/// Update this track's micro-timing feel for the next block it reads.
/// Strictly zero-allocation on both native and WasmGC.
///
/// During continuous playback, the track preserves a monotonic global step
/// cursor so live timing adjustments never re-trigger an already-fired step
/// or drop an upcoming step (a step pulled behind the current block start
/// fires immediately at `offset = 0`). On `stop()`/`start()`, `clock.advance()`,
/// a `StepRate` change, or a block not read to its end, the cursor re-syncs
/// from the clock.
pub fn[T] Track::set_timing(self : Track[T], timing : Timing) -> Unit {
  self.playhead.pending_timing = timing
}

///|
/// A pattern bound to one track. Keep the cue to play it more than once.
struct Cue[T] {
  playhead : Playhead[T]
  clip : Clip[T]
}

///|
/// Allocate the playback storage for another pattern during setup.
/// The pattern can have a different length, capacity and rate.
pub fn[T] Track::cue(self : Track[T], steps : Steps[T]) -> Cue[T] {
  { playhead: self.playhead, clip: Clip::new(steps), }
}

///|
/// Select this pattern for the next block the track reads, keeping the clock
/// phase.
pub fn[T] Cue::play(self : Cue[T]) -> Unit {
  self.playhead.selected = self.clip
}

///|
/// Take pending edits, cue selection and timing for the clock's open block.
fn[T] Track::open_block(self : Track[T]) -> Unit {
  let clock = self.playhead.clock
  if self.seen_epoch != clock.transport_epoch {
    self.read_to = -1L
    self.seen_epoch = clock.transport_epoch
  }
  let same_rate = self.playhead.take_pending()
  self.sync_to_clock(same_rate)
  self.playhead.ratchet_min_step()
  self.read_to = -1L
  self.opened = clock.blocks
  self.mark_read_to_the_end()
}

///|
/// Find the first boundary for this block. When it starts where the track has
/// read to, with an unchanged `StepRate`, keep the monotonic global step
/// cursor so live `set_timing()` updates neither duplicate nor drop steps;
/// otherwise re-sync from the clock, which drops every step before this block.
/// Distances are in ticks scaled by the rate's step count.
fn[T] Track::sync_to_clock(self : Track[T], same_rate : Bool) -> Unit {
  let clock = self.playhead.clock
  let period_ticks = self.playhead.period_ticks
  let steps_per_period = self.playhead.rate.steps.to_int64()
  let loop_length = self.playhead.length.to_int64()
  let swing_scaled = self.playhead.swing_scaled
  let delay_scaled = self.playhead.delay_scaled
  self.distance_per_sample = clock.block_milli * steps_per_period
  if same_rate && clock.block_start == self.read_to {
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
      self.playhead.ratchet_to(self.next_period_index, self.next_local_k - 1L)
    }
    return
  }
  self.playhead.clear_min_step()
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
}

///|
/// Move to one boundary and fill the reusable view, including rests.
fn[T] Track::read_step(self : Track[T], block : Block) -> Bool {
  let clock = self.playhead.clock
  guard clock.is_open(block) else {
    if !(clock.has_open_block() && self.opened == clock.blocks) {
      self.view.payload = None
    }
    return false
  }
  if self.opened != clock.blocks {
    self.open_block()
  }
  guard self.read_to < 0L else {
    self.view.payload = None
    return false
  }
  let offset = if self.distance_to_next_step <= 0L {
    0L
  } else {
    @clock_grid.ceil_div(self.distance_to_next_step, self.distance_per_sample)
  }
  // Several boundaries can land on one sample. Advance one at a time.
  let index = self.next_step_index
  let step = self.view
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
  self.mark_read_to_the_end()
  true
}

///|
/// Record the end of the open block once none of its steps is left. Only
/// boundaries at or before the last sample can play in a block.
fn[T] Track::mark_read_to_the_end(self : Track[T]) -> Unit {
  let clock = self.playhead.clock
  let last_sample_distance = (clock.block_frames - 1).to_int64() *
    self.distance_per_sample
  if self.distance_to_next_step > last_sample_distance {
    self.read_to = clock.ticks
  }
}

///|
/// The next step of `block`, rests included. A rest is a step with an empty
/// payload. `None` ends the block; a `block` that is not the clock's open one
/// has no steps. Steps left unread when the clock moves on are dropped, never
/// delivered late. The track reuses the view it returns.
pub fn[T] Track::next(self : Track[T], block : Block) -> StepView[T]? {
  guard self.read_step(block) else { return None }
  Some(self.view)
}

///|
/// `next`, passing over the rests.
pub fn[T] Track::next_hit(self : Track[T], block : Block) -> StepView[T]? {
  while self.read_step(block) {
    if self.view.payload is Some(_) {
      return Some(self.view)
    }
  }
  None
}
