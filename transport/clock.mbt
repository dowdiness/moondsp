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
pub(all) suberror TimeOutOfRange

///|
pub extend TimeOutOfRange with Eq::{not_equal, equal}

///|
pub extend TimeOutOfRange with @moonbitlang/core/debug.Debug::{to_repr}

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
const BEATS_PER_CYCLE : Int64 = 4L

///|
pub struct Clock {
  priv mut sample : Int64
  priv mut ticks : Int64
  priv scale : Int64
  priv mut tempo : Tempo
}

///|
pub struct SampleRate {
  priv hz : Int64
}

///|
pub fn SampleRate::SampleRate(
  hz : Double,
) -> SampleRate raise InvalidSampleRate {
  guard hz >= 1.0 && hz <= 384000.0 && hz.to_int64().to_double() == hz else {
    raise InvalidSampleRate
  }
  { hz: hz.to_int64(), }
}

///|
pub fn Clock::at_start(tempo : Tempo, sample_rate : SampleRate) -> Clock {
  {
    sample: 0L,
    ticks: 0L,
    scale: sample_rate.hz * 60000L * BEATS_PER_CYCLE,
    tempo,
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
fn gcd(a : Int64, b : Int64) -> Int64 {
  for a = a, b = b; b != 0L; {
    continue b, a % b
  } nobreak {
    a
  }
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
pub fn Clock::position_num(self : Clock) -> Int64 {
  self.ticks / gcd(self.ticks, self.scale)
}

///|
pub fn Clock::position_den(self : Clock) -> Int64 {
  self.scale / gcd(self.ticks, self.scale)
}

///|
pub fn Clock::set_tempo(self : Clock, tempo : Tempo) -> Unit {
  self.tempo = tempo
}

///|
pub fn Clock::reset(self : Clock) -> Unit {
  self.sample = 0L
  self.ticks = 0L
}

///|
fn Clock::reaches(self : Clock, to : Int64) -> Bool {
  let elapsed = to - self.sample
  !mul_overflows(elapsed, self.tempo.milli) &&
  !add_overflows(self.ticks, elapsed * self.tempo.milli)
}

///|
fn Clock::ticks_at(self : Clock, to : Int64) -> Int64 {
  self.ticks + (to - self.sample) * self.tempo.milli
}

///|
pub fn Clock::advance(self : Clock, count : UInt32) -> TimeOutOfRange? {
  let count = count.to_uint64().reinterpret_as_int64()
  guard !add_overflows(self.sample, count) && self.reaches(self.sample + count) else {
    return Some(TimeOutOfRange)
  }
  let to = self.sample + count
  self.ticks = self.ticks_at(to)
  self.sample = to
  None
}

///|
fn wide_high(a : Int64, b : Int64) -> UInt64 {
  let a = a.reinterpret_as_uint64()
  let b = b.reinterpret_as_uint64()
  let mask = 0xFFFFFFFFUL
  let low = (a & mask) * (b & mask)
  let cross_a = (a >> 32) * (b & mask)
  let cross_b = (a & mask) * (b >> 32)
  let carry = ((low >> 32) + (cross_a & mask) + (cross_b & mask)) >> 32
  (a >> 32) * (b >> 32) + (cross_a >> 32) + (cross_b >> 32) + carry
}

///|
fn ceil_ticks(num : Int64, den : Int64, scale : Int64) -> Int64 {
  if !mul_overflows(num, scale) {
    return ceil_div(num * scale, den)
  }
  let high = wide_high(num, scale)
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
  let ceil = if remainder > 0UL { quotient + 1UL } else { quotient }
  if ceil > MAX_TIME.reinterpret_as_uint64() {
    -1L
  } else {
    ceil.reinterpret_as_int64()
  }
}

///|
pub struct Reachable(@pattern.Rational)

///|
pub fn Clock::reachable(
  self : Clock,
  position : @pattern.Rational,
) -> Reachable? {
  guard position.num >= 0L &&
    ceil_ticks(position.num, position.den, self.scale) >= 0L else {
    return None
  }
  Some(Reachable(position))
}

///|
fn Clock::ticks_of(self : Clock, position : Reachable) -> Int64 {
  let ticks = ceil_ticks(position.0.num, position.0.den, self.scale)
  guard ticks >= 0L else {
    abort("a position reachable only on a clock of a lower sample rate")
  }
  ticks
}

///|
/// The positions a clock can be at: whole ticks of one `scale`th of a cycle,
/// whatever the tempo.
pub struct TickGrid {
  priv scale : Int64
}

///|
pub fn Clock::grid(self : Clock) -> TickGrid {
  { scale: self.scale, }
}

///|
/// The first position on the grid at or after `position`, or `None` for a
/// position no clock on this grid can reach.
pub fn TickGrid::at_or_after(
  self : TickGrid,
  position : @pattern.Rational,
) -> @pattern.Rational? {
  guard position.num >= 0L else { return None }
  let ticks = ceil_ticks(position.num, position.den, self.scale)
  guard ticks >= 0L else { return None }
  Some(@pattern.Rational(ticks, self.scale))
}

///|
pub fn Clock::has_reached(self : Clock, position : Reachable) -> Bool {
  self.ticks_of(position) <= self.ticks
}

///|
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
) -> @pattern.Rational {
  let milli = match tempo {
    Some(tempo) => tempo.milli
    None => self.tempo.milli
  }
  @pattern.Rational(frames.count.to_int64() * milli, self.scale)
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
  self.sample + ceil_div(self.ticks_of(position) - self.ticks, self.tempo.milli)
}
