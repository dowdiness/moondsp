///|
#derive(Eq, Debug)
pub(all) suberror InvalidSampleRate

///|
pub extend InvalidSampleRate with Eq::{not_equal, equal}

///|
pub extend InvalidSampleRate with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidBlockSize

///|
pub extend InvalidBlockSize with Eq::{not_equal, equal}

///|
pub extend InvalidBlockSize with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) suberror ClockExhausted

///|
pub extend ClockExhausted with Eq::{not_equal, equal}

///|
pub extend ClockExhausted with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Outcome of advancing a `Clock` or rendering a transport-driven block.
#derive(Eq, Debug)
pub(all) enum ClockStatus {
  Completed
  Exhausted
}

///|
pub extend ClockStatus with Eq::{not_equal, equal}

///|
pub extend ClockStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Whether the clock operation completed without reaching its representable limit.
pub fn ClockStatus::is_completed(self : ClockStatus) -> Bool {
  self is Completed
}

///|
#derive(Eq, Debug)
pub suberror TempoOutOfRange

///|
pub extend TempoOutOfRange with Eq::{not_equal, equal}

///|
pub extend TempoOutOfRange with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn TempoOutOfRange::message(_ : TempoOutOfRange) -> String {
  "tempo must be 0.001..1000 BPM"
}

///|
#valtype
#derive(Eq, Debug)
pub struct Tempo {
  priv milli : Int64
}

///|
pub extend Tempo with Eq::{not_equal, equal}

///|
pub extend Tempo with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn Tempo::Tempo(bpm : Double) -> Tempo raise TempoOutOfRange {
  guard bpm >= 0.001 && bpm <= 1000.0 else { raise TempoOutOfRange }
  Tempo::of_milli((bpm * 1000.0 + 0.5).to_int64())
}

///|
fn Tempo::of_milli(milli : Int64) -> Tempo raise TempoOutOfRange {
  guard milli >= 1L && milli <= 1000000L else { raise TempoOutOfRange }
  { milli, }
}

///|
pub fn Tempo::bpm(self : Tempo) -> Double {
  self.milli.to_double() / 1000.0
}

///|
pub fn Tempo::milli_bpm(self : Tempo) -> Int32 {
  self.milli.to_int()
}

///|
pub fn Tempo::from_valid_milli(milli : Int32) -> Tempo {
  guard milli >= 1 && milli <= 1000000 else { abort("invalid sealed tempo") }
  { milli: milli.to_int64(), }
}

///|
pub struct Clock {
  priv mut sample : Int64
  priv mut ticks : Int64
  priv scale : Int64
  priv last_tick : Int64
  priv mut tempo : Tempo
  priv mut running : Bool
  priv mut last_sample_ticks : Int64
  priv mut block_start : Int64
  priv mut block_prev_sample_ticks : Int64
  priv mut block_milli : Int64
  priv mut block_frames : Int32
  priv mut transport_epoch : UInt64
  priv mut block_gen : UInt64
}

///|
#valtype
pub struct SampleRate {
  priv hz : Int64
}

///|
pub fn SampleRate::SampleRate(
  hz : Double,
) -> SampleRate raise InvalidSampleRate {
  guard hz >= 1.0 &&
    hz <= FASTEST_RATE.to_double() &&
    hz.to_int64().to_double() == hz else {
    raise InvalidSampleRate
  }
  { hz: hz.to_int64(), }
}

///|
/// The validated sample rate in hertz.
pub fn SampleRate::hz(self : SampleRate) -> Double {
  self.hz.to_double()
}

///|
pub fn Clock::at_start(tempo : Tempo, sample_rate : SampleRate) -> Clock {
  let scale = sample_rate.hz * @clock_grid.TICKS_PER_HZ
  {
    sample: 0L,
    ticks: 0L,
    scale,
    last_tick: @clock_grid.last_tick(scale),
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
pub fn Clock::tempo(self : Clock) -> Tempo {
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
  self.scale
}

///|
/// Width of the next block at the current tempo, without advancing.
pub fn Clock::block_ticks(self : Clock, frames : BlockFrames) -> Int64 {
  frames.count.to_int64() * self.tempo.milli
}

///|
/// Current musical position in cycles as an exact reduced fraction.
pub fn Clock::position(self : Clock) -> @time.Rational {
  @time.Rational(self.ticks, self.scale)
}

///|
pub fn Clock::set_tempo(self : Clock, tempo : Tempo) -> Unit {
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
pub fn Clock::begin_block(self : Clock, frames : BlockFrames) -> ClockStatus {
  guard self.running else { return Completed }
  let start = self.ticks
  // The preceding sample may have used a different tempo.
  let previous_sample_ticks = self.last_sample_ticks
  guard self.advance(frames.count.reinterpret_as_uint()) is Completed else {
    return Exhausted
  }
  self.block_start = start
  self.block_prev_sample_ticks = previous_sample_ticks
  self.block_milli = self.tempo.milli
  self.block_frames = frames.count
  self.block_gen += 1UL
  Completed
}

///|
fn Clock::reaches(self : Clock, to : Int64) -> Bool {
  let elapsed = to - self.sample
  !mul_overflows(elapsed, self.tempo.milli) &&
  !add_overflows(self.ticks, elapsed * self.tempo.milli) &&
  self.ticks_at(to) <= self.last_tick
}

///|
fn Clock::ticks_at(self : Clock, to : Int64) -> Int64 {
  self.ticks + (to - self.sample) * self.tempo.milli
}

///|
fn Clock::can_advance(self : Clock, count : Int64) -> Bool {
  !add_overflows(self.sample, count) && self.reaches(self.sample + count)
}

///|
/// The exact exclusive end of the next block, if it fits. Callers that
/// evaluate fallible queries can do so before committing a clock advance.
pub fn Clock::block_end(self : Clock, frames : BlockFrames) -> @time.Rational? {
  let count = frames.count.to_int64()
  guard self.can_advance(count) else { return None }
  Some(@time.Rational(self.ticks_at(self.sample + count), self.scale))
}

///|
/// Skip samples at the current tempo without opening a block. The next
/// block picks up after the last skipped sample. A zero count changes nothing.
pub fn Clock::advance(self : Clock, count : UInt32) -> ClockStatus {
  guard count > 0U else { return Completed }
  let count = count.to_uint64().reinterpret_as_int64()
  guard self.can_advance(count) else { return Exhausted }
  let to = self.sample + count
  self.ticks = self.ticks_at(to)
  self.sample = to
  self.last_sample_ticks = self.tempo.milli
  Completed
}

///|
fn ceil_ticks(num : Int64, den : Int64, scale : Int64) -> Int64 {
  if !mul_overflows(num, scale) {
    return ceil_div(num * scale, den)
  }
  let high = @clock_grid.wide_high(num, scale)
  let low = (num * scale).reinterpret_as_uint64()
  let divisor = den.reinterpret_as_uint64()
  guard high < divisor else { return -1L }
  let mut remainder = high
  let mut quotient = 0UL
  for bit = 63; bit >= 0; bit = bit - 1 {
    remainder = (remainder << 1) | ((low >> bit) & 1UL)
    quotient = quotient << 1
    if remainder >= divisor {
      remainder = remainder - divisor
      quotient = quotient | 1UL
    }
  }
  let limit = MAX_TIME.reinterpret_as_uint64()
  if quotient > limit || (remainder > 0UL && quotient == limit) {
    return -1L
  }
  let ceil = if remainder > 0UL { quotient + 1UL } else { quotient }
  ceil.reinterpret_as_int64()
}

///|
pub struct Reachable(@time.Rational)

///|
const FASTEST_RATE : Int64 = @clock_grid.MAX_HZ

///|
const FASTEST_SCALE : Int64 = FASTEST_RATE * @clock_grid.TICKS_PER_HZ

///|
/// Round an exact finite endpoint once on this grid. A negative result is
/// outside the common transport horizon, even on a slower device.
pub fn Clock::endpoint_tick(self : Clock, num : Int64, den : Int64) -> Int64 {
  guard num >= 0L && den > 0L && ceil_ticks(num, den, FASTEST_SCALE) >= 0L else {
    return -1L
  }
  ceil_ticks(num, den, self.scale)
}

///|
pub fn reachable(position : @time.Rational) -> Reachable? {
  guard position.num >= 0L &&
    ceil_ticks(position.num, position.den, FASTEST_SCALE) >= 0L else {
    return None
  }
  Some(Reachable(position))
}

///|
fn Clock::ticks_of(self : Clock, position : Reachable) -> Int64 {
  ceil_ticks(position.0.num, position.0.den, self.scale)
}

///|
#valtype
pub struct TickGrid {
  priv scale : Int64
}

///|
pub fn Clock::grid(self : Clock) -> TickGrid {
  { scale: self.scale, }
}

///|
pub struct Tick(Reachable)

///|
pub fn TickGrid::at_or_after(
  self : TickGrid,
  position : @time.Rational,
) -> Tick? {
  guard reachable(position) is Some(position) else { return None }
  let ticks = ceil_ticks(position.0.num, position.0.den, self.scale)
  reachable(@time.Rational(ticks, self.scale)).map(position => Tick(position))
}

///|
pub fn Clock::has_reached(self : Clock, position : Reachable) -> Bool {
  self.ticks_of(position) <= self.ticks
}

///|
pub fn Clock::has_reached_position(
  self : Clock,
  position : @time.Rational,
) -> Bool {
  position.num >= 0L &&
  ceil_ticks(position.num, position.den, FASTEST_SCALE) >= 0L &&
  ceil_ticks(position.num, position.den, self.scale) <= self.ticks
}

///|
#valtype
pub struct BlockFrames {
  priv count : Int32
}

///|
pub fn BlockFrames::BlockFrames(
  count : Int32,
) -> BlockFrames raise InvalidBlockSize {
  guard count >= 1 && count <= 65536 else { raise InvalidBlockSize }
  { count, }
}

///|
pub fn Clock::block_span(
  self : Clock,
  frames : BlockFrames,
  tempo? : Tempo,
) -> @time.Rational {
  let milli = match tempo {
    Some(tempo) => tempo.milli
    None => self.tempo.milli
  }
  @time.Rational(frames.count.to_int64() * milli, self.scale)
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
pub fn Clock::sample_at(self : Clock, position : Reachable) -> Int64 {
  self.sample_at_tick(self.ticks_of(position))
}

///|
/// The first frame on or after a tick already checked against this grid.
#internal(transport_grid)
pub fn Clock::sample_at_tick(self : Clock, tick : Int64) -> Int64 {
  self.sample + ceil_div(tick - self.ticks, self.tempo.milli)
}
