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
pub fn Span::whole_frames(n : Int32) -> Span {
  { frames: n, excess: 0L, }
}

///|
/// The player keeps only the distance between its current sample and
/// the requested musical cut. The recording package can never rewind it.
pub(open) trait Cursor {
  fn excess(Self) -> Int64
  fn commit(Self, Span) -> Unit
}

///|
/// Round an interval once, accounting for samples already consumed by the
/// previous cut. With no new frame, the interval uses only that credit.
/// Otherwise the new remainder is smaller than one frame at this tempo.
pub fn measure(
  duration : @time.Rational,
  rate : @transport.SampleRate,
  tempo : @transport.Tempo,
  credit~ : Int64 = 0L,
) -> Span? {
  let clock = @transport.Clock::at_start(tempo, rate)
  let ticks = clock.endpoint_tick(duration.num, duration.den)
  guard ticks >= 0L else { return None }
  let due = ticks - credit
  let frames = if due > 0L { clock.sample_at_tick(due) } else { 0L }
  guard frames <= MAX_FRAMES else { return None }
  // At most MAX_FRAMES times 1,000,000 ticks fits in Int64.
  let excess = frames * tempo.milli_bpm().to_int64() - due
  Some({ frames: frames.to_int(), excess, })
}
