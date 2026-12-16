///|
/// A pattern or song prepared for an offline renderer. Preparing a snapshot
/// preserves source tracking and leaves the renderer's clock and voices alone.
pub struct PlaybackSnapshot {
  priv raw : @playback.PlaybackSnapshot
}

///|
/// An entry has no known period or exceeds `@pattern.MAX_PERIOD` cycles.
#derive(Eq, Debug)
pub(all) suberror InvalidLoopPeriod

///|
/// Prepare a repeating pattern. Each entry keeps its own period.
pub fn[O] PlaybackSnapshot::pattern(
  pattern : @pattern.PatternSnapshot[@score.ScoreEvent, O],
) -> PlaybackSnapshot raise InvalidLoopPeriod {
  guard pattern.looping() is Some(looping) else { raise InvalidLoopPeriod }
  { raw: @playback.PlaybackSnapshot::pattern(looping), }
}

///|
/// Prepare a song to play once. Set `repeat=true` to repeat the entire
/// arrangement without resetting the transport or releasing voices.
pub fn[O] PlaybackSnapshot::song(
  song : @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, O]],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  { raw: @playback.PlaybackSnapshot::song(song, repeat~), }
}

///|
/// Whether this is a song rather than a pattern.
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.raw.is_song()
}

///|
/// Number of source entries, including occurrences outside the current cycle.
pub fn PlaybackSnapshot::material_count(self : PlaybackSnapshot) -> Int32 {
  self.raw.material_count()
}

///|
pub fn PlaybackSnapshot::query(
  self : PlaybackSnapshot,
  arc : @pattern.TimeSpan,
) -> Array[@pattern.Event[@score.ScoreEvent]] raise @pattern.QueryError {
  self.raw.query_events(arc)
}

///|
pub fn PlaybackSnapshot::finite_end(self : PlaybackSnapshot) -> @time.Rational? {
  self.raw.finite_end()
}
