///|
#valtype
priv struct TimedStep {
  index : Int32
  phase_num : Int64
  phase_den : Int64
}

///|
/// The clock position in the playing loop. The index and payload always
/// refer to the same block, even while the editable pattern is changing.
pub struct Playhead[T] {
  priv clock : Clock
  priv mut selected : Clip[T]
  priv mut slots : FixedArray[T?]
  priv mut length : Int32
  priv mut rate : StepRate
  priv mut period_ticks : Int64
  priv mut timing : Timing
  priv mut swing_scaled : Int64
  priv mut delay_scaled : Int64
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
    slots: clip.slots,
    length: clip.source.length(),
    rate,
    period_ticks,
    timing,
    swing_scaled: scale_milli(period_ticks, timing.swing_milli),
    delay_scaled: scale_milli(period_ticks, timing.delay_milli),
  }
}

///|
fn[T] Playhead::begin_block(self : Playhead[T], timing : Timing) -> Unit {
  self.selected.sync()
  self.slots = self.selected.slots
  self.length = self.selected.source.length()
  self.rate = self.selected.source.step_rate()
  self.period_ticks = self.rate.period_ticks(self.clock)
  self.timing = timing
  self.swing_scaled = scale_milli(self.period_ticks, timing.swing_milli)
  self.delay_scaled = scale_milli(self.period_ticks, timing.delay_milli)
}

///|
fn[T] Playhead::locate_timed(self : Playhead[T]) -> TimedStep {
  let period_ticks = self.period_ticks
  let steps_per_period = self.rate.steps.to_int64()
  let loop_length = self.length.to_int64()
  let swing_scaled = self.swing_scaled
  let delay_scaled = self.delay_scaled
  let tick = self.clock.ticks
  let period_index = floor_div(tick, period_ticks)
  let scaled = (tick - period_index * period_ticks) * steps_per_period
  let mut local_k = floor_div(scaled, period_ticks) + 1L
  while (period_index > 0L || local_k > 0L) &&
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
  let start = step_fire_rel(
    period_index,
    local_k,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  if start > scaled {
    return { index: 0, phase_num: 0L, phase_den: 1L, }
  }
  let end_ = step_fire_rel(
    period_index,
    local_k + 1L,
    period_ticks~,
    steps_per_period~,
    swing_scaled~,
    delay_scaled~,
  )
  let index = loop_index_of(
    period_index, local_k, steps_per_period, loop_length,
  )
  if end_ > start {
    { index, phase_num: scaled - start, phase_den: end_ - start, }
  } else {
    { index, phase_num: 0L, phase_den: 1L, }
  }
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
/// independent of the number of steps already read.
pub fn[T] Playhead::index(self : Playhead[T]) -> Int32 {
  if self.timing.is_straight() {
    step_index_at(
      self.clock.ticks,
      period_ticks=self.period_ticks,
      steps_per_period=self.rate.steps.to_int64(),
      loop_length=self.length.to_int64(),
    )
  } else {
    self.locate_timed().index
  }
}

///|
/// Exact fractional progress through the current step, in `[0, 1)`.
pub fn[T] Playhead::phase(self : Playhead[T]) -> @time.Rational {
  if self.timing.is_straight() {
    let phase_numerator = phase_numerator_at(
      self.clock.ticks,
      period_ticks=self.period_ticks,
      steps_per_period=self.rate.steps.to_int64(),
    )
    @time.Rational(phase_numerator, self.period_ticks)
  } else {
    let step = self.locate_timed()
    @time.Rational(step.phase_num, step.phase_den)
  }
}
