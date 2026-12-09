///|
pub const RATE : Int32 = 48000

///|
const MAX_TAIL_SECONDS : Double = 3600.0

///|
pub struct Cycles {
  priv count : Int32
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror NotPositive {
  NotPositive
}

///|
pub fn NotPositive::message(_ : NotPositive) -> String {
  "expected a positive integer"
}

///|
pub fn Cycles::Cycles(count : Int32) -> Cycles raise NotPositive {
  guard count > 0 else { raise NotPositive }
  { count, }
}

///|
pub fn Cycles::count(self : Cycles) -> Int32 {
  self.count
}

///|
/// A bounded nonnegative duration, independent of the sample rate.
pub struct Tail {
  priv seconds : Double
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror TailOutOfRange {
  TailOutOfRange
}

///|
pub fn TailOutOfRange::message(_ : TailOutOfRange) -> String {
  "expected seconds from 0 to \{MAX_TAIL_SECONDS.to_int()}"
}

///|
pub fn Tail::Tail(seconds : Double) -> Tail raise TailOutOfRange {
  guard seconds >= 0.0 && seconds <= MAX_TAIL_SECONDS else {
    raise TailOutOfRange
  }
  { seconds, }
}

///|
fn Tail::frames_at_hz(self : Tail, hz : Double) -> Int64 {
  (self.seconds * hz).round().to_int64()
}

///|
/// The tail rounded to frames at the given validated rate.
pub fn Tail::frames_at(self : Tail, rate : @transport.SampleRate) -> Int64 {
  self.frames_at_hz(rate.hz())
}

///|
/// The tail rounded to frames at the CLI's render rate.
pub fn Tail::frames(self : Tail) -> Int64 {
  self.frames_at_hz(RATE.to_double())
}
