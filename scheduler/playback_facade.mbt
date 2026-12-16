///|
/// Music an offline renderer can play. Patterns loop, songs play once,
/// and `song.repeat()` repeats the whole arrangement.
trait Playable {
  fn snapshot(Self) -> PlaybackSnapshot raise FitError
}

///|
/// A reusable view of the events the renderer will play.
pub struct PlaybackSnapshot {
  priv raw : @playback.PlaybackSnapshot
}

///|
/// Capture the music for queries or reuse across renders. To play it
/// directly, pass the pattern or song to `renderer.play`.
pub fn[M : Playable] PlaybackSnapshot::PlaybackSnapshot(
  music : M,
) -> PlaybackSnapshot raise FitError {
  M::snapshot(music)
}

///|
pub impl[O] Playable for @pattern.PatternSnapshot[@score.ScoreEvent, O] with fn snapshot(
  self,
) {
  guard self.looping() is Some(looping) else { raise InvalidLoopPeriod }
  { raw: @playback.PlaybackSnapshot::pattern(looping), }
}

///|
pub impl[O] Playable for @song.Song[
  @pattern.PatternSnapshot[@score.ScoreEvent, O],
] with fn snapshot(self) {
  { raw: @playback.PlaybackSnapshot::song(self), }
}

///|
pub impl[O] Playable for @song.RepeatingSong[
  @pattern.PatternSnapshot[@score.ScoreEvent, O],
] with fn snapshot(self) {
  { raw: @playback.PlaybackSnapshot::song(self.0, repeat=true), }
}

///|
pub impl Playable for PlaybackSnapshot with fn snapshot(self) {
  self
}

///|
/// Whether the music is a song, including a repeating song.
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
