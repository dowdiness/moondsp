///|
/// The clock position in the playing loop. The index and payload always
/// refer to the same block, even while the editable pattern is changing.
pub struct Playhead[T] {
  priv clock : Clock
  priv mut selected : Clip[T]
  priv mut pending_timing : Timing
  priv mut slots : FixedArray[T?]
  priv mut length : Int32
  priv mut rate : StepRate
  priv mut period_ticks : Int64
  priv mut swing_scaled : Int64
  priv mut delay_scaled : Int64
  priv mut has_min_step : Bool
  priv mut min_epoch : UInt64
  priv mut min_period_index : Int64
  priv mut min_local_k : Int64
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
fn[T] Playhead::begin_block(self : Playhead[T]) -> Unit {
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
}

///|
fn[T] Playhead::set_min_step(
  self : Playhead[T],
  period_index : Int64,
  local_k : Int64,
) -> Unit {
  self.has_min_step = true
  self.min_epoch = self.clock.transport_epoch
  self.min_period_index = period_index
  self.min_local_k = local_k
}

///|
fn[T] Playhead::clear_min_step(self : Playhead[T]) -> Unit {
  self.has_min_step = false
}

///|
/// Ratchet `min_step` forward to at least the step located at `self.clock.ticks`
/// so subsequent continuous blocks never regress `Playhead::index()` even if a
/// step boundary fell on the exclusive end of the block before `set_timing()`.
fn[T] Playhead::ratchet_min_step(self : Playhead[T]) -> Unit {
  let period_ticks = self.period_ticks
  let steps_per_period = self.rate.steps.to_int64()
  let tick = self.clock.ticks
  let mut period_index = floor_div(tick, period_ticks)
  let scaled = (tick - period_index * period_ticks) * steps_per_period
  let mut local_k = locate_local_k(
    period_index,
    scaled,
    period_ticks~,
    steps_per_period~,
    swing_scaled=self.swing_scaled,
    delay_scaled=self.delay_scaled,
  )
  while local_k < 0L {
    local_k += steps_per_period
    period_index -= 1L
  }
  while local_k >= steps_per_period {
    local_k -= steps_per_period
    period_index += 1L
  }
  if !self.has_min_step ||
    self.min_epoch != self.clock.transport_epoch ||
    step_is_before(
      self.min_period_index,
      self.min_local_k,
      period_index,
      local_k,
      steps_per_period,
    ) {
    self.set_min_step(period_index, local_k)
  }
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
  if self.has_min_step &&
    self.min_epoch == self.clock.transport_epoch &&
    step_is_before(
      period_index,
      local_k,
      self.min_period_index,
      self.min_local_k,
      steps_per_period,
    ) {
    return loop_index_of(
      self.min_period_index,
      self.min_local_k,
      steps_per_period,
      self.length.to_int64(),
    )
  }
  loop_index_of(period_index, local_k, steps_per_period, self.length.to_int64())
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
  if self.has_min_step &&
    self.min_epoch == self.clock.transport_epoch &&
    step_is_before(
      period_index,
      local_k,
      self.min_period_index,
      self.min_local_k,
      steps_per_period,
    ) {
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
