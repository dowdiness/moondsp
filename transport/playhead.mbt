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
}

///|
fn[T] Playhead::new(clock : Clock, clip : Clip[T]) -> Playhead[T] {
  let rate = clip.source.step_rate()
  {
    clock,
    selected: clip,
    slots: clip.slots,
    length: clip.source.length(),
    rate,
    period_ticks: clock.ticks_per_cycle() * rate.cycles.to_int64(),
  }
}

///|
fn[T] Playhead::begin_block(self : Playhead[T]) -> Unit {
  self.selected.sync()
  self.slots = self.selected.slots
  self.length = self.selected.source.length()
  self.rate = self.selected.source.step_rate()
  self.period_ticks = self.clock.ticks_per_cycle() * self.rate.cycles.to_int64()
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
  step_index_at(
    self.clock.ticks,
    period_ticks=self.period_ticks,
    steps_per_period=self.rate.steps.to_int64(),
    loop_length=self.length.to_int64(),
  )
}

///|
/// Exact fractional progress through the current step, in `[0, 1)`.
pub fn[T] Playhead::phase(self : Playhead[T]) -> @time.Rational {
  let phase_numerator = phase_numerator_at(
    self.clock.ticks,
    period_ticks=self.period_ticks,
    steps_per_period=self.rate.steps.to_int64(),
  )
  @time.Rational(phase_numerator, self.period_ticks)
}
