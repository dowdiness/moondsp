///|
/// Names one block opened by `Clock::next_block`. Pass it to `Track::next` or
/// `Track::next_hit`. Once the clock has moved on, it yields no steps.
/// It holds the low 32 bits of the clock's count of blocks.
#derive(Eq, Debug)
struct Block(UInt32)

///|
struct Clock {
  mut sample : Int64
  mut ticks : Int64
  grid : @meter.TickGrid
  last_tick : Int64
  mut tempo : @meter.Tempo
  mut running : Bool
  mut last_sample_ticks : Int64
  mut block_start : Int64
  mut block_prev_sample_ticks : Int64
  mut block_milli : Int64
  /// Block sizes are positive. Zero means there is no open block.
  mut block_frames : Int32
  /// How many blocks this clock has opened.
  mut blocks : UInt64
  mut transport_epoch : UInt64
}

///|
pub fn Clock::at_start(
  tempo : @meter.Tempo,
  sample_rate : @meter.SampleRate,
) -> Clock {
  let grid = @meter.TickGrid(sample_rate)
  {
    sample: 0L,
    ticks: 0L,
    grid,
    last_tick: grid.last_tick(),
    tempo,
    running: false,
    last_sample_ticks: 1L,
    block_start: 0L,
    block_prev_sample_ticks: 1L,
    block_milli: 1L,
    block_frames: 0,
    blocks: 0UL,
    transport_epoch: 0UL,
  }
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
pub fn Clock::ticks_per_cycle(self : Clock) -> Int64 {
  self.grid.ticks_per_cycle()
}

///|
/// Width of the next block at the current tempo, without advancing.
pub fn Clock::block_ticks(self : Clock, frames : @meter.BlockFrames) -> Int64 {
  self.grid.block_ticks(frames, self.tempo)
}

///|
/// Current musical position in cycles as an exact reduced fraction.
pub fn Clock::position(self : Clock) -> @time.Rational {
  @time.Rational(self.ticks, self.grid.ticks_per_cycle())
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
/// Move time past the next block and open it for the tracks to read. Returns
/// `None` when the clock is stopped, and when the block does not fit before
/// the clock's limit: the clock then keeps running, but time does not move.
pub fn Clock::next_block(self : Clock, frames : @meter.BlockFrames) -> Block? {
  guard self.running else { return None }
  let start = self.ticks
  // The preceding sample may have used a different tempo.
  let previous_sample_ticks = self.last_sample_ticks
  let count = frames.count()
  guard self.advance(count.reinterpret_as_uint()) is Completed else {
    return None
  }
  self.block_start = start
  self.block_prev_sample_ticks = previous_sample_ticks
  self.block_milli = self.tempo.milli_bpm().to_int64()
  self.block_frames = count
  self.blocks += 1UL
  Some(self.block())
}

///|
/// The name of the last block opened.
fn Clock::block(self : Clock) -> Block {
  Block(self.blocks.to_uint())
}

///|
fn Clock::has_open_block(self : Clock) -> Bool {
  self.block_frames > 0
}

///|
/// Whether `block` is the one the tracks can read now.
fn Clock::is_open(self : Clock, block : Block) -> Bool {
  self.has_open_block() && self.block() == block
}

///|
fn Clock::reaches(self : Clock, to : Int64) -> Bool {
  let elapsed = to - self.sample
  let milli = self.tempo.milli_bpm().to_int64()
  !@clock_grid.mul_overflows(elapsed, milli) &&
  !@clock_grid.add_overflows(self.ticks, elapsed * milli) &&
  self.ticks_at(to) <= self.last_tick
}

///|
fn Clock::ticks_at(self : Clock, to : Int64) -> Int64 {
  self.ticks + (to - self.sample) * self.tempo.milli_bpm().to_int64()
}

///|
fn Clock::can_advance(self : Clock, count : Int64) -> Bool {
  !@clock_grid.add_overflows(self.sample, count) &&
  self.reaches(self.sample + count)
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
  Some(
    @time.Rational(
      self.ticks_at(self.sample + count),
      self.grid.ticks_per_cycle(),
    ),
  )
}

///|
/// Skip samples at the current tempo. The next block picks up after the
/// last skipped sample. Once time has moved, the block that was open is over.
/// A zero count, or a count that does not fit, changes nothing.
pub fn Clock::advance(self : Clock, count : UInt32) -> @meter.ClockStatus {
  guard count > 0U else { return Completed }
  let count = count.to_uint64().reinterpret_as_int64()
  guard self.can_advance(count) else { return Exhausted }
  let to = self.sample + count
  self.ticks = self.ticks_at(to)
  self.sample = to
  self.last_sample_ticks = self.tempo.milli_bpm().to_int64()
  self.block_frames = 0
  Completed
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
/// Musical span of the next block at the clock's current tempo.
pub fn Clock::block_span(
  self : Clock,
  frames : @meter.BlockFrames,
) -> @time.Rational {
  self.grid.block_span(frames, self.tempo)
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
