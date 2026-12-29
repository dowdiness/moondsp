///|
#derive(Eq, Debug)
pub(all) suberror InvalidSampleRate

///|
#derive(Eq, Debug)
pub(all) suberror InvalidBlockSize

///|
#derive(Eq, Debug)
pub(all) suberror ClockExhausted

///|
/// Outcome of advancing a `Clock` or evaluating a transport-driven block.
#derive(Eq, Debug)
pub(all) enum ClockStatus {
  Completed
  Exhausted
}

///|
/// Whether the clock operation completed without reaching its representable limit.
pub fn ClockStatus::is_completed(self : ClockStatus) -> Bool {
  self is Completed
}

///|
#derive(Eq, Debug)
pub suberror TempoOutOfRange

///|
pub fn TempoOutOfRange::message(_ : TempoOutOfRange) -> String {
  "tempo must be 0.001..1000 BPM"
}

///|
// `pub` keeps the layout visible to `#valtype` holders in other packages.
#valtype
#derive(Eq, Debug)
#warnings("-pub_struct_all_private")
pub struct Tempo {
  priv milli : Int64
}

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
/// Minimum whole frames needed to cover `ticks` at this tempo.
pub fn Tempo::frames_for_ticks(self : Tempo, ticks : Int64) -> Int64 {
  ceil_div(ticks, self.milli)
}

///|
const FASTEST_RATE : Int64 = @clock_grid.MAX_HZ

///|
const FASTEST_SCALE : Int64 = FASTEST_RATE * @clock_grid.TICKS_PER_HZ

///|
const MAX_TIME : Int64 = 9223372036854775807L

///|
#valtype
#derive(Eq, Debug)
struct SampleRate {
  hz : Int64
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
#valtype
#derive(Eq, Debug)
struct BlockFrames {
  count : Int32
}

///|
pub fn BlockFrames::BlockFrames(
  count : Int32,
) -> BlockFrames raise InvalidBlockSize {
  guard count >= 1 && count <= 65536 else { raise InvalidBlockSize }
  { count, }
}

///|
/// Number of audio frames in this validated block.
pub fn BlockFrames::count(self : BlockFrames) -> Int32 {
  self.count
}

///|
/// Immutable snapshot of a transport position (unboxed `#valtype`).
#valtype
#derive(Eq, Debug)
pub struct ClockMoment {
  tick : Int64
  tempo : Tempo
}

///|
pub fn ClockMoment::ClockMoment(tick : Int64, tempo : Tempo) -> ClockMoment {
  { tick, tempo, }
}

///|
pub struct Reachable(@time.Rational)

///|
pub struct Tick(Reachable)

///|
#valtype
#derive(Eq, Debug)
struct TickGrid {
  scale : Int64
}

///|
pub fn TickGrid::TickGrid(sample_rate : SampleRate) -> TickGrid {
  { scale: sample_rate.hz * @clock_grid.TICKS_PER_HZ, }
}

///|
pub fn TickGrid::ticks_per_cycle(self : TickGrid) -> Int64 {
  self.scale
}

///|
pub fn TickGrid::last_tick(self : TickGrid) -> Int64 {
  @clock_grid.last_tick(self.scale)
}

///|
/// Width of a block in ticks at the given tempo.
pub fn TickGrid::block_ticks(
  _self : TickGrid,
  frames : BlockFrames,
  tempo : Tempo,
) -> Int64 {
  frames.count.to_int64() * tempo.milli
}

///|
/// Musical span of a block at the given tempo on this grid.
pub fn TickGrid::block_span(
  self : TickGrid,
  frames : BlockFrames,
  tempo : Tempo,
) -> @time.Rational {
  @time.Rational(frames.count.to_int64() * tempo.milli, self.scale)
}

///|
/// Round an exact finite endpoint once on this grid. A negative result is
/// outside the common transport horizon, even on a slower device.
pub fn TickGrid::endpoint_tick(
  self : TickGrid,
  num : Int64,
  den : Int64,
) -> Int64 {
  guard num >= 0L && den > 0L && ceil_ticks(num, den, FASTEST_SCALE) >= 0L else {
    return -1L
  }
  ceil_ticks(num, den, self.scale)
}

///|
pub fn TickGrid::ticks_of(self : TickGrid, position : Reachable) -> Int64 {
  ceil_ticks(position.0.numerator, position.0.denominator, self.scale)
}

///|
pub fn TickGrid::at_or_after(
  self : TickGrid,
  position : @time.Rational,
) -> Tick? {
  guard reachable(position) is Some(position) else { return None }
  let ticks = ceil_ticks(
    position.0.numerator,
    position.0.denominator,
    self.scale,
  )
  reachable(@time.Rational(ticks, self.scale)).map(position => Tick(position))
}

///|
pub fn reachable(position : @time.Rational) -> Reachable? {
  guard !position.is_negative() &&
    ceil_ticks(position.numerator, position.denominator, FASTEST_SCALE) >= 0L else {
    return None
  }
  Some(Reachable(position))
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
fn ceil_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator > 0L {
    quotient + 1L
  } else {
    quotient
  }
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
