///|
#derive(Eq, Debug)
pub(all) suberror TransportError {
  InvalidTempo
  InvalidSampleRate
  InvalidBlockSize
  TimeOutOfRange
}

///|
pub extend TransportError with Eq::{not_equal, equal}

///|
pub extend TransportError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Exact millibeats per minute, rounded to nearest (ties upward) on input.
/// One cycle is `BEATS_PER_CYCLE` beats (a 4/4 bar), so 120 BPM plays
/// 0.5 cycles per second. Supported range: 0.001 through 1000 BPM.
#derive(Eq, Debug)
pub struct Tempo {
  priv milli : Int64
}

///|
pub extend Tempo with Eq::{not_equal, equal}

///|
pub extend Tempo with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn Tempo::from_bpm(bpm : Double) -> Result[Tempo, TransportError] {
  if bpm.is_nan() || bpm.is_inf() || bpm < 0.001 || bpm > 1000.0 {
    Err(InvalidTempo)
  } else {
    Ok({ milli: (bpm * 1000.0 + 0.5).to_int64(), })
  }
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
/// One affine segment anchored at a sample. Position ticks use
/// sample_rate * 60000 * BEATS_PER_CYCLE per cycle, so edits do not
/// accumulate denominators.
#derive(Eq, Debug)
pub struct Clock {
  priv sample : Int64
  priv ticks : Int64
  priv scale : Int64
  priv tempo : Tempo
}

///|
pub extend Clock with Eq::{not_equal, equal}

///|
pub extend Clock with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn Clock::at_start(
  tempo : Tempo,
  sample_rate : Double,
) -> Result[Clock, TransportError] {
  if sample_rate.is_nan() ||
    sample_rate.is_inf() ||
    sample_rate < 1.0 ||
    sample_rate > 384000.0 ||
    sample_rate.to_int64().to_double() != sample_rate {
    return Err(InvalidSampleRate)
  }
  Ok({
    sample: 0L,
    ticks: 0L,
    scale: sample_rate.to_int64() * 60000L * BEATS_PER_CYCLE,
    tempo,
  })
}

///|
const MAX_TIME : Int64 = 9223372036854775807L

///|
/// Whether `a + b` falls outside `-MAX_TIME..=MAX_TIME`.
fn add_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a > MAX_TIME - b) || (b < 0L && a < -MAX_TIME - b)
}

///|
/// Whether `a * b` falls outside `-MAX_TIME..=MAX_TIME`. Excluding
/// Int64::min keeps abs and negation representable.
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
pub fn Clock::position(
  self : Clock,
  sample : Int64,
) -> Result[@pattern.Rational, TransportError] {
  position_at(self.sample, self.ticks, self.scale, self.tempo.milli, sample)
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
/// The moving end of a clock: the scheduler's own position, which it advances
/// block by block without constructing anything. Read it through scalars, or
/// take a `Clock` of where it stands.
pub struct Playhead {
  priv mut sample : Int64
  priv mut ticks : Int64
  priv mut scale : Int64
  priv mut milli : Int64
}

///|
pub fn Playhead::Playhead(clock : Clock) -> Playhead {
  {
    sample: clock.sample,
    ticks: clock.ticks,
    scale: clock.scale,
    milli: clock.tempo.milli,
  }
}

///|
/// Stand where `from` stands, at its tempo and sample rate.
pub fn Playhead::assign(self : Playhead, from : Clock) -> Unit {
  self.sample = from.sample
  self.ticks = from.ticks
  self.scale = from.scale
  self.milli = from.tempo.milli
}

///|
/// Move `count` samples forward. When the new position is unrepresentable,
/// return why and stay where it is.
pub fn Playhead::advance(self : Playhead, count : UInt32) -> TransportError? {
  let count = count.to_uint64().reinterpret_as_int64()
  guard !add_overflows(self.sample, count) &&
    reaches(self.sample, self.ticks, self.milli, self.sample + count) else {
    return Some(TimeOutOfRange)
  }
  self.ticks = ticks_at(
    self.sample,
    self.ticks,
    self.milli,
    self.sample + count,
  )
  self.sample += count
  None
}

///|
/// A clock standing where this playhead stands.
pub fn Playhead::clock(self : Playhead) -> Clock {
  {
    sample: self.sample,
    ticks: self.ticks,
    scale: self.scale,
    tempo: { milli: self.milli, },
  }
}

///|
pub fn Playhead::sample(self : Playhead) -> Int64 {
  self.sample
}

///|
pub fn Playhead::bpm(self : Playhead) -> Double {
  self.milli.to_double() / 1000.0
}

///|
/// Current zero-based musical cycle position.
pub fn Playhead::cycle_position(self : Playhead) -> Double {
  self.ticks.to_double() / self.scale.to_double()
}

///|
/// The exact current position is `position_num() / position_den()`, in
/// lowest terms with a positive denominator.
pub fn Playhead::position_num(self : Playhead) -> Int64 {
  self.ticks / gcd(self.ticks, self.scale)
}

///|
/// See `position_num`.
pub fn Playhead::position_den(self : Playhead) -> Int64 {
  self.scale / gcd(self.ticks, self.scale)
}

///|
pub fn Playhead::position(
  self : Playhead,
  sample : Int64,
) -> Result[@pattern.Rational, TransportError] {
  position_at(self.sample, self.ticks, self.scale, self.milli, sample)
}

///|
pub fn Playhead::sample_at(
  self : Playhead,
  position : @pattern.Rational,
) -> Result[Int64, TransportError] {
  sample_of(self.sample, self.ticks, self.scale, self.milli, position)
}

///|
/// Whether the position at `to`, which is not before `sample`, is
/// representable on the segment through `(sample, ticks)` at `milli`.
fn reaches(sample : Int64, ticks : Int64, milli : Int64, to : Int64) -> Bool {
  let elapsed = to - sample
  !mul_overflows(elapsed, milli) && !add_overflows(ticks, elapsed * milli)
}

///|
/// The position at `to` in ticks; `reaches` must hold.
fn ticks_at(sample : Int64, ticks : Int64, milli : Int64, to : Int64) -> Int64 {
  ticks + (to - sample) * milli
}

///|
fn position_at(
  sample : Int64,
  ticks : Int64,
  scale : Int64,
  milli : Int64,
  at : Int64,
) -> Result[@pattern.Rational, TransportError] {
  guard at >= 0L && reaches(sample, ticks, milli, at) else {
    return Err(TimeOutOfRange)
  }
  Ok(@pattern.Rational(ticks_at(sample, ticks, milli, at), scale))
}

///|
pub struct BlockFrames {
  priv count : Int32
}

///|
pub fn BlockFrames::new(count : Int32) -> Result[BlockFrames, TransportError] {
  guard count >= 1 && count <= 65536 else { return Err(InvalidBlockSize) }
  Ok({ count, })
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
/// Convert on the current affine segment, including endpoints of existing
/// notes. Cancel common factors before multiplying; never wrap.
pub fn Clock::sample_at(
  self : Clock,
  position : @pattern.Rational,
) -> Result[Int64, TransportError] {
  sample_of(self.sample, self.ticks, self.scale, self.tempo.milli, position)
}

///|
fn sample_of(
  sample : Int64,
  ticks : Int64,
  scale : Int64,
  milli : Int64,
  position : @pattern.Rational,
) -> Result[Int64, TransportError] {
  let g = gcd(scale, position.den)
  let den = position.den / g
  let per_den = scale / g
  guard !mul_overflows(position.num, per_den) &&
    !mul_overflows(ticks, den) &&
    !add_overflows(position.num * per_den, -(ticks * den)) else {
    return Err(TimeOutOfRange)
  }
  let num = position.num * per_den - ticks * den
  let cancel = gcd(if num < 0L { -num } else { num }, milli)
  let per_sample = milli / cancel
  guard !mul_overflows(den, per_sample) else { return Err(TimeOutOfRange) }
  let numerator = num / cancel
  let denominator = den * per_sample
  let quotient = numerator / denominator
  let ceil = if numerator % denominator > 0L { quotient + 1L } else { quotient }
  guard !add_overflows(sample, ceil) else { return Err(TimeOutOfRange) }
  Ok(sample + ceil)
}
