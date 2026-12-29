///|
struct Clock {
  mut sample : Int64
  mut ticks : Int64
  grid : @meter.TickGrid
  scale : Int64
  last_tick : Int64
  mut tempo : @meter.Tempo
  mut running : Bool
  mut last_sample_ticks : Int64
  mut block_start : Int64
  mut block_prev_sample_ticks : Int64
  mut block_milli : Int64
  mut block_frames : Int32
  mut transport_epoch : UInt64
  mut block_gen : UInt64
}

///|
pub fn Clock::at_start(
  tempo : @meter.Tempo,
  sample_rate : @meter.SampleRate,
) -> Clock {
  let grid = @meter.TickGrid(sample_rate)
  let scale = grid.ticks_per_cycle()
  {
    sample: 0L,
    ticks: 0L,
    grid,
    scale,
    last_tick: grid.last_tick(),
    tempo,
    running: false,
    last_sample_ticks: 1L,
    block_start: 0L,
    block_prev_sample_ticks: 1L,
    block_milli: 1L,
    block_frames: 0,
    transport_epoch: 0UL,
    block_gen: 0UL,
  }
}

///|
const MAX_TIME : Int64 = 9223372036854775807L

///|
fn add_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a > MAX_TIME - b) || (b <= 0L && a < -MAX_TIME - b)
}

///|
fn mul_overflows(a : Int64, b : Int64) -> Bool {
  let min = -MAX_TIME - 1L
  if a == min || b == min {
    return true
  }
  let aa = if a < 0L { -a } else { a }
  let bb = if b < 0L { -b } else { b }
  bb != 0L && aa > MAX_TIME / bb
}

///|
pub fn Clock::tempo(self : Clock) -> @meter.Tempo {
  self.tempo
}

///|
pub fn Clock::sample(self : Clock) -> Int64 {
  self.sample
}

///|
/// Exact musical position on this clock's fixed tick grid.
pub fn Clock::tick(self : Clock) -> Int64 {
  self.ticks
}

///|
/// Immutable snapshot of this clock's current tick and tempo.
pub fn Clock::moment(self : Clock) -> @meter.ClockMoment {
  @meter.ClockMoment(self.ticks, self.tempo)
}

///|
pub fn Clock::ticks_per_cycle(self : Clock) -> Int64 {
  self.scale
}

///|
/// Width of the next block at the current tempo, without advancing.
pub fn Clock::block_ticks(self : Clock, frames : @meter.BlockFrames) -> Int64 {
  self.grid.block_ticks(frames, self.tempo)
}

///|
/// Current musical position in cycles as an exact reduced fraction.
pub fn Clock::position(self : Clock) -> @time.Rational {
  @time.Rational(self.ticks, self.scale)
}

///|
pub fn Clock::set_tempo(self : Clock, tempo : @meter.Tempo) -> Unit {
  self.tempo = tempo
}

///|
pub fn Clock::reset(self : Clock) -> Unit {
  self.sample = 0L
  self.ticks = 0L
  self.last_sample_ticks = 1L
  self.block_start = 0L
  self.block_prev_sample_ticks = 1L
  self.block_milli = 1L
  self.block_frames = 0
  self.transport_epoch += 1UL
}

///|
pub fn Clock::start(self : Clock) -> Unit {
  self.reset()
  self.running = true
}

///|
pub fn Clock::stop(self : Clock) -> Unit {
  self.running = false
  self.block_frames = 0
  self.transport_epoch += 1UL
}

///|
pub fn Clock::is_running(self : Clock) -> Bool {
  self.running
}

///|
pub fn Clock::begin_block(
  self : Clock,
  frames : @meter.BlockFrames,
) -> @meter.ClockStatus {
  guard self.running else { return Completed }
  let start = self.ticks
  // The preceding sample may have used a different tempo.
  let previous_sample_ticks = self.last_sample_ticks
  let count = frames.count()
  guard self.advance(count.reinterpret_as_uint()) is Completed else {
    return Exhausted
  }
  self.block_start = start
  self.block_prev_sample_ticks = previous_sample_ticks
  self.block_milli = self.tempo.milli_bpm().to_int64()
  self.block_frames = count
  self.block_gen += 1UL
  Completed
}

///|
fn Clock::reaches(self : Clock, to : Int64) -> Bool {
  let elapsed = to - self.sample
  let milli = self.tempo.milli_bpm().to_int64()
  !mul_overflows(elapsed, milli) &&
  !add_overflows(self.ticks, elapsed * milli) &&
  self.ticks_at(to) <= self.last_tick
}

///|
fn Clock::ticks_at(self : Clock, to : Int64) -> Int64 {
  self.ticks + (to - self.sample) * self.tempo.milli_bpm().to_int64()
}

///|
fn Clock::can_advance(self : Clock, count : Int64) -> Bool {
  !add_overflows(self.sample, count) && self.reaches(self.sample + count)
}

///|
/// The exact exclusive end of the next block, if it fits. Callers that
/// evaluate fallible queries can do so before committing a clock advance.
pub fn Clock::block_end(
  self : Clock,
  frames : @meter.BlockFrames,
) -> @time.Rational? {
  let count = frames.count().to_int64()
  guard self.can_advance(count) else { return None }
  Some(@time.Rational(self.ticks_at(self.sample + count), self.scale))
}

///|
/// Skip samples at the current tempo without opening a block. The next
/// block picks up after the last skipped sample. A zero count changes nothing.
pub fn Clock::advance(self : Clock, count : UInt32) -> @meter.ClockStatus {
  guard count > 0U else { return Completed }
  let count = count.to_uint64().reinterpret_as_int64()
  guard self.can_advance(count) else { return Exhausted }
  let to = self.sample + count
  self.ticks = self.ticks_at(to)
  self.sample = to
  self.last_sample_ticks = self.tempo.milli_bpm().to_int64()
  Completed
}

///|
/// Round an exact finite endpoint once on this grid. A negative result is
/// outside the common transport horizon, even on a slower device.
pub fn Clock::endpoint_tick(self : Clock, num : Int64, den : Int64) -> Int64 {
  self.grid.endpoint_tick(num, den)
}

///|
pub fn Clock::grid(self : Clock) -> @meter.TickGrid {
  self.grid
}

///|
pub fn Clock::has_reached(self : Clock, position : @meter.Reachable) -> Bool {
  self.grid.ticks_of(position) <= self.ticks
}

///|
pub fn Clock::has_reached_position(
  self : Clock,
  position : @time.Rational,
) -> Bool {
  let tick = self.grid.endpoint_tick(position.numerator, position.denominator)
  tick >= 0L && tick <= self.ticks
}

///|
pub fn Clock::block_span(
  self : Clock,
  frames : @meter.BlockFrames,
  tempo? : @meter.Tempo,
) -> @time.Rational {
  self.grid.block_span(frames, tempo.unwrap_or(self.tempo))
}

///|
fn ceil_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator > 0L {
    quotient + 1L
  } else {
    quotient
  }
}

///|
pub fn Clock::sample_at(self : Clock, position : @meter.Reachable) -> Int64 {
  self.sample_at_tick(self.grid.ticks_of(position))
}

///|
/// The first frame on or after a tick already checked against this grid.
#internal(transport_grid)
pub fn Clock::sample_at_tick(self : Clock, tick : Int64) -> Int64 {
  self.sample + self.tempo.frames_for_ticks(tick - self.ticks)
}
