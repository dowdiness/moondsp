///|
/// The clock position in the playing loop. The index and payload always
/// refer to the same block, even while the editable pattern is changing.
struct Playhead[T] {
  clock : Clock
  mut selected : Clip[T]
  mut pending_timing : Timing
  mut slots : FixedArray[T?]
  mut length : Int32
  mut rate : StepRate
  mut period_ticks : Int64
  mut swing_scaled : Int64
  mut delay_scaled : Int64
  mut has_min_step : Bool
  mut min_epoch : UInt64
  mut min_period_index : Int64
  mut min_local_k : Int64
}

///|
fn[T] Playhead::new(
  clock : Clock,
  clip : Clip[T],
  timing : Timing,
) -> Playhead[T] {
  let rate = clip.source.step_rate()
  let period_ticks = rate.period_ticks(clock)
  {
    clock,
    selected: clip,
    pending_timing: timing,
    slots: clip.slots,
    length: clip.source.length(),
    rate,
    period_ticks,
    swing_scaled: scale_units(period_ticks, timing.swing_units),
    delay_scaled: scale_units(period_ticks, timing.delay_units),
    has_min_step: false,
    min_epoch: clock.transport_epoch,
    min_period_index: 0L,
    min_local_k: 0L,
  }
}

///|
/// Snapshot the selected clip and pending timing for the current block.
/// Returns `true` when `StepRate` is unchanged from the previous block.
fn[T] Playhead::take_pending(self : Playhead[T]) -> Bool {
  let prev_rate = self.rate
  self.selected.sync()
  self.slots = self.selected.slots
  self.length = self.selected.source.length()
  self.rate = self.selected.source.step_rate()
  self.period_ticks = self.rate.period_ticks(self.clock)
  self.swing_scaled = scale_units(
    self.period_ticks,
    self.pending_timing.swing_units,
  )
  self.delay_scaled = scale_units(
    self.period_ticks,
    self.pending_timing.delay_units,
  )
  self.rate == prev_rate
}

///|
fn[T] Playhead::clear_min_step(self : Playhead[T]) -> Unit {
  self.has_min_step = false
}

///|
/// Whether the track has read a block since the clock last started, stopped
/// or was reset. `min_step` is the floor that block left.
fn[T] Playhead::has_floor(self : Playhead[T]) -> Bool {
  self.has_min_step && self.min_epoch == self.clock.transport_epoch
}

///|
/// Normalize `(period_index, local_k)` and advance the monotonic floor to at
/// least that global step.
fn[T] Playhead::ratchet_to(
  self : Playhead[T],
  period_index : Int64,
  local_k : Int64,
) -> Unit {
  let steps_per_period = self.rate.steps.to_int64()
  let mut p = period_index
  let mut k = local_k
  while k < 0L {
    k += steps_per_period
    p -= 1L
  }
  while k >= steps_per_period {
    k -= steps_per_period
    p += 1L
  }
  if !self.has_floor() ||
    step_is_before(
      self.min_period_index,
      self.min_local_k,
      p,
      k,
      steps_per_period,
    ) {
    self.has_min_step = true
    self.min_epoch = self.clock.transport_epoch
    self.min_period_index = p
    self.min_local_k = k
  }
}

///|
/// Ratchet `min_step` forward to at least the step located at `self.clock.ticks`
/// so subsequent continuous blocks never regress `Playhead::index()` even if a
/// step boundary fell on the exclusive end of the block before `set_timing()`.
fn[T] Playhead::ratchet_min_step(self : Playhead[T]) -> Unit {
  let period_ticks = self.period_ticks
  let steps_per_period = self.rate.steps.to_int64()
  let tick = self.clock.ticks
  let period_index = floor_div(tick, period_ticks)
  let scaled = (tick - period_index * period_ticks) * steps_per_period
  let local_k = locate_local_k(
    period_index,
    scaled,
    period_ticks~,
    steps_per_period~,
    swing_scaled=self.swing_scaled,
    delay_scaled=self.delay_scaled,
  )
  self.ratchet_to(period_index, local_k)
}

///|
fn[T] Playhead::is_clamped(
  self : Playhead[T],
  period_index : Int64,
  local_k : Int64,
  steps_per_period : Int64,
) -> Bool {
  self.has_floor() &&
  step_is_before(
    period_index,
    local_k,
    self.min_period_index,
    self.min_local_k,
    steps_per_period,
  )
}

///|
fn locate_local_k(
  period_index : Int64,
  scaled : Int64,
  period_ticks~ : Int64,
  steps_per_period~ : Int64,
  swing_scaled~ : Int64,
  delay_scaled~ : Int64,
) -> Int64 {
  let mut local_k = floor_div(scaled, period_ticks) + 1L
  while !is_global_step_zero(period_index, local_k, steps_per_period) &&
        step_fire_rel(
          period_index,
          local_k,
          period_ticks~,
          steps_per_period~,
          swing_scaled~,
          delay_scaled~,
        ) >
        scaled {
    local_k -= 1L
  }
  local_k
}

///|
/// Number of steps in the playing loop.
pub fn[T] Playhead::length(self : Playhead[T]) -> Int32 {
  self.length
}

///|
/// Rate of the playing loop.
pub fn[T] Playhead::step_rate(self : Playhead[T]) -> StepRate {
  self.rate
}

///|
/// The hit or rest at this position in the playing loop.
pub fn[T] Playhead::payload(self : Playhead[T]) -> T? {
  self.slots[self.index()]
}

///|
/// Loop index at the clock position (the exclusive end of the block),
/// independent of the number of steps already read. With a positive track
/// `delay`, returns `0` before step 0 fires. During continuous playback, never
/// regresses behind an already-fired step when `Track::set_timing()` shifts
/// boundaries forward.
pub fn[T] Playhead::index(self : Playhead[T]) -> Int32 {
  let period_ticks = self.period_ticks
  let steps_per_period = self.rate.steps.to_int64()
  let tick = self.clock.ticks
  let period_index = floor_div(tick, period_ticks)
  let scaled = (tick - period_index * period_ticks) * steps_per_period
  let local_k = locate_local_k(
    period_index,
    scaled,
    period_ticks~,
    steps_per_period~,
    swing_scaled=self.swing_scaled,
    delay_scaled=self.delay_scaled,
  )
  if self.is_clamped(period_index, local_k, steps_per_period) {
    loop_index_of(
      self.min_period_index,
      self.min_local_k,
      steps_per_period,
      self.length.to_int64(),
    )
  } else {
    loop_index_of(
      period_index,
      local_k,
      steps_per_period,
      self.length.to_int64(),
    )
  }
}

///|
/// Exact fractional progress through the current step, in `[0, 1)`. With a
/// positive track `delay`, returns `0/1` before step 0 fires. While clamped to
/// an already-fired step after a forward `Track::set_timing()` shift, returns
/// `0/1` until the clock reaches the new boundary.
pub fn[T] Playhead::phase(self : Playhead[T]) -> @time.Rational {
  let period_ticks = self.period_ticks
  let steps_per_period = self.rate.steps.to_int64()
  let swing_scaled = self.swing_scaled
  let delay_scaled = self.delay_scaled
  let tick = self.clock.ticks
  let period_index = floor_div(tick, period_ticks)
  let scaled = (tick - period_index * period_ticks) * steps_per_period
  let local_k = locate_local_k(
    period_index,
    scaled,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  if self.is_clamped(period_index, local_k, steps_per_period) {
    return @time.Rational(0L, 1L)
  }
  let start = step_fire_rel(
    period_index,
    local_k,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  if start > scaled {
    return @time.Rational(0L, 1L)
  }
  let end_ = step_fire_rel(
    period_index,
    local_k + 1L,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  if end_ > start {
    @time.Rational(scaled - start, end_ - start)
  } else {
    @time.Rational(0L, 1L)
  }
}
