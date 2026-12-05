///|
#derive(Eq, Debug)
pub(all) suberror TransportError {
  InvalidSampleRate
  InvalidBlockSize
  TimeOutOfRange
  InvalidStepCount
}

///|
pub extend TransportError with Eq::{not_equal, equal}

///|
pub extend TransportError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// A tempo outside 0.001..1000 BPM.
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
/// A tempo the transport plays: exact millibeats per minute, from 1 through
/// 1000000, the range in which every conversion's intermediate products are
/// checked. One cycle is `BEATS_PER_CYCLE` beats (a 4/4 bar), so 120 BPM
/// plays 0.5 cycles per second.
#derive(Eq, Debug)
pub struct Tempo {
  priv milli : Int64
}

///|
pub extend Tempo with Eq::{not_equal, equal}

///|
pub extend Tempo with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// `bpm` beats per minute, rounded to the nearest 0.001 BPM (ties upward),
/// or `TempoOutOfRange` outside 0.001..1000.
pub fn Tempo::Tempo(bpm : Double) -> Tempo raise TempoOutOfRange {
  guard bpm >= 0.001 && bpm <= 1000.0 else { raise TempoOutOfRange }
  Tempo::of_milli((bpm * 1000.0 + 0.5).to_int64())
}

///|
/// `milli` thousandths of a beat per minute, or `TempoOutOfRange` outside
/// 1..1000000.
fn Tempo::of_milli(milli : Int64) -> Tempo raise TempoOutOfRange {
  guard milli >= 1L && milli <= 1000000L else { raise TempoOutOfRange }
  { milli, }
}

///|
pub fn Tempo::bpm(self : Tempo) -> Double {
  self.milli.to_double() / 1000.0
}

///|
/// Beats in one pattern cycle. A four-step pattern plays quarter notes at the
/// authored BPM without `slow(4)`.
const BEATS_PER_CYCLE : Int64 = 4L

///|
#derive(Eq, Debug)
pub struct Clock {
  priv mut sample : Int64
  priv mut ticks : Int64
  priv mut scale : Int64
  priv mut tempo : Tempo
}

///|
pub extend Clock with Eq::{not_equal, equal}

///|
pub extend Clock with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn Clock::at_start(
  tempo : Tempo,
  sample_rate : Double,
) -> Clock raise TransportError {
  if sample_rate.is_nan() ||
    sample_rate.is_inf() ||
    sample_rate < 1.0 ||
    sample_rate > 384000.0 ||
    sample_rate.to_int64().to_double() != sample_rate {
    raise InvalidSampleRate
  }
  {
    sample: 0L,
    ticks: 0L,
    scale: sample_rate.to_int64() * 60000L * BEATS_PER_CYCLE,
    tempo,
  }
}

///|
const MAX_TIME : Int64 = 9223372036854775807L

///|
fn add_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a > MAX_TIME - b) || (b < 0L && a < -MAX_TIME - b)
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
pub fn Clock::now(self : Clock) -> @pattern.Rational {
  @pattern.Rational(self.ticks, self.scale)
}

///|
pub fn Clock::cycle_position(self : Clock) -> Double {
  self.ticks.to_double() / self.scale.to_double()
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
pub fn Clock::with_tempo(self : Clock, tempo : Tempo) -> Clock {
  { ..self, tempo, }
}

///|
pub fn Clock::reset(self : Clock) -> Clock {
  { ..self, sample: 0L, ticks: 0L, }
}

///|
pub fn Clock::assign(self : Clock, from : Clock) -> Unit {
  self.sample = from.sample
  self.ticks = from.ticks
  self.scale = from.scale
  self.tempo = from.tempo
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
pub fn Clock::advance(self : Clock, count : UInt32) -> TransportError? {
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
pub fn Clock::position(
  self : Clock,
  at : Int64,
) -> @pattern.Rational raise TransportError {
  guard at >= 0L && self.reaches(at) else { raise TimeOutOfRange }
  @pattern.Rational(self.ticks_at(at), self.scale)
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
/// `a * b >= c * d` for non-negative operands, without overflow.
fn product_at_least(a : Int64, b : Int64, c : Int64, d : Int64) -> Bool {
  let high = wide_high(a, b)
  let other = wide_high(c, d)
  high > other ||
  (
    high == other &&
    (a * b).reinterpret_as_uint64() >= (c * d).reinterpret_as_uint64()
  )
}

///|
fn ticks_of(position : @pattern.Rational, scale : Int64) -> BigInt {
  let scaled = BigInt::from_int64(position.num) * BigInt::from_int64(scale)
  let den = BigInt::from_int64(position.den)
  if scaled % den > 0N {
    scaled / den + 1N
  } else {
    scaled / den
  }
}

///|
pub fn Clock::can_reach(self : Clock, position : @pattern.Rational) -> Bool {
  ticks_of(position, self.scale) <= BigInt::from_int64(MAX_TIME)
}

///|
/// The first sample of the current tempo at `position`, once the clock has
/// reached it.
pub fn Clock::reached(self : Clock, position : @pattern.Rational) -> Int64? {
  guard position.num < 0L ||
    product_at_least(self.ticks, position.den, position.num, self.scale) else {
    return None
  }
  let behind = (BigInt::from_int64(self.ticks) - ticks_of(position, self.scale)) /
    BigInt::from_int64(self.tempo.milli)
  Some(self.sample - behind.to_int64())
}

///|
pub struct BlockFrames {
  priv count : Int32
}

///|
pub fn BlockFrames::BlockFrames(
  count : Int32,
) -> BlockFrames raise TransportError {
  guard count >= 1 && count <= 65536 else { raise InvalidBlockSize }
  { count, }
}

///|
pub fn Clock::block_span(
  self : Clock,
  frames : BlockFrames,
  tempo : Tempo,
) -> @pattern.Rational {
  @pattern.Rational(frames.count.to_int64() * tempo.milli, self.scale)
}

///|
/// `numerator / denominator` rounded up, for a positive denominator: the
/// first whole sample at or after an exact position.
fn ceil_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator > 0L {
    quotient + 1L
  } else {
    quotient
  }
}

///|
/// The first sample at or after `position` on the current tempo, including
/// endpoints of existing notes, or `TimeOutOfRange`.
pub fn Clock::sample_at(
  self : Clock,
  position : @pattern.Rational,
) -> Int64 raise TransportError {
  let output = Ref(0L)
  if self.sample_at_into(position, output) is Some(error) {
    raise error
  }
  output.val
}

///|
/// `sample_at`, writing the sample into `output`, which a refusal leaves
/// unchanged. Converts on the current affine segment, cancelling common
/// factors before multiplying; never wraps.
pub fn Clock::sample_at_into(
  self : Clock,
  position : @pattern.Rational,
  output : Ref[Int64],
) -> TransportError? {
  let g = gcd(self.scale, position.den)
  let den = position.den / g
  let per_den = self.scale / g
  guard !mul_overflows(position.num, per_den) &&
    !mul_overflows(self.ticks, den) &&
    !add_overflows(position.num * per_den, -(self.ticks * den)) else {
    return Some(TimeOutOfRange)
  }
  let num = position.num * per_den - self.ticks * den
  let cancel = gcd(if num < 0L { -num } else { num }, self.tempo.milli)
  let per_sample = self.tempo.milli / cancel
  guard !mul_overflows(den, per_sample) else { return Some(TimeOutOfRange) }
  let ceil = ceil_div(num / cancel, den * per_sample)
  guard !add_overflows(self.sample, ceil) else { return Some(TimeOutOfRange) }
  output.val = self.sample + ceil
  None
}
