///|
/// Largest stereo recording that fits in one interleaved array.
pub const MAX_FRAMES : Int64 = 1073741823L

///|
/// A requested musical endpoint lies on or just before the first sample
/// of the next take. Keep that difference in ticks, even across tempo edits.
pub struct Span {
  frames : Int32
  excess : Int64
}

///|
pub fn Span::from_frames(n : Int64) -> Span? {
  guard 0L <= n && n <= MAX_FRAMES else { return None }
  Some({ frames: n.to_int(), excess: 0L, })
}

///|
/// A cut can consume musical time without reading another sample.
pub fn Span::empty(credit~ : Int64) -> Span {
  { frames: 0, excess: credit, }
}

///|
/// The player keeps only the distance between its current sample and
/// the requested musical cut. The recording package can never rewind it.
pub(open) trait Cursor {
  fn excess(Self) -> Int64
  fn commit(Self, Span) -> Unit
}

///|
pub(all) suberror MeasureError {
  Unreachable
  TooLong
}

///|
/// Round an interval once, accounting for samples already consumed by the
/// previous cut. With no new frame, the interval uses only that credit.
/// Otherwise the new remainder is smaller than one frame at this tempo.
pub fn measure(
  duration : @time.Rational,
  rate : @meter.SampleRate,
  tempo : @meter.Tempo,
  credit~ : Int64 = 0L,
) -> Span raise MeasureError {
  let grid = @meter.TickGrid(rate)
  let ticks = grid.endpoint_tick(duration.numerator, duration.denominator)
  guard ticks >= 0L else { raise Unreachable }
  guard ticks > credit else { return Span::empty(credit=credit - ticks) }
  let due = ticks - credit
  let frames = tempo.frames_for_ticks(due)
  guard frames <= MAX_FRAMES else { raise TooLong }
  // At most MAX_FRAMES times 1,000,000 ticks fits in Int64.
  let excess = frames * tempo.milli_bpm().to_int64() - due
  { frames: frames.to_int(), excess, }
}

///|
/// Stop admitting attacks while existing voices and effects keep sounding.
pub(open) trait Performance {
  fn finish_score(Self) -> Unit
}

///|
/// A player goes from one performance to another at its caller's wish.
pub(open) trait Performer {
  /// Another number once it plays another score, or one from the start.
  fn performance(Self) -> Int32
}
