///|
/// Origin kind a `LoopingPattern` carries into `PlaybackSnapshot::pattern`:
/// `Unit` for untracked snapshots, `@pattern.EventOrigin` for tracked
/// snapshots.
pub trait PlaybackOrigin {
  fn pattern_snapshot(@pattern.LoopingPattern[@score.ScoreEvent, Self]) -> PlaybackSnapshot
}

///|
pub impl PlaybackOrigin for Unit with fn pattern_snapshot(pattern) {
  { raw: @playback.PlaybackSnapshot::pattern(pattern), }
}

///|
pub impl PlaybackOrigin for @pattern.EventOrigin with fn pattern_snapshot(
  pattern,
) {
  { raw: @playback.PlaybackSnapshot::pattern(pattern), }
}

///|
/// Section content a `Song` carries into `PlaybackSnapshot::song`:
/// `@pattern.UntrackedPatternSnapshot` or `@pattern.TrackedPatternSnapshot`.
pub trait PlaybackSongContent: @song.SongContent {
  fn song_snapshot(@song.Song[Self], repeat~ : Bool) -> PlaybackSnapshot
}

///|
pub impl PlaybackSongContent for @pattern.UntrackedPatternSnapshot[
  @score.ScoreEvent,
] with fn song_snapshot(song, repeat~) {
  { raw: @playback.PlaybackSnapshot::song(song, repeat~), }
}

///|
pub impl PlaybackSongContent for @pattern.TrackedPatternSnapshot[
  @score.ScoreEvent,
] with fn song_snapshot(song, repeat~) {
  { raw: @playback.PlaybackSnapshot::song(song, repeat~), }
}

///|
/// Prepared scheduler input for the next authoring snapshot commit: one
/// pattern or lowered song, built once. Patterns and songs share the same
/// pending slot so callers have one coherent staging boundary. Whether its
/// events carry event origins is decided by the material it was built from.
pub struct PlaybackSnapshot {
  priv raw : @playback.PlaybackSnapshot
}

///|
/// A pattern that plays forever: an untracked or tracked snapshot's
/// `looping()`.
pub fn[O : PlaybackOrigin] PlaybackSnapshot::pattern(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, O],
) -> PlaybackSnapshot {
  O::pattern_snapshot(pattern)
}

///|
/// A song that ends after its last occurrence, or repeats without resetting
/// the transport or releasing voices when `repeat` is true.
pub fn[C : PlaybackSongContent] PlaybackSnapshot::song(
  song : @song.Song[C],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  C::song_snapshot(song, repeat~)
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
) -> Array[@pattern.Event[@score.ScoreEvent]] {
  self.raw.query_events(arc)
}

///|
pub fn PlaybackSnapshot::finite_end(self : PlaybackSnapshot) -> @time.Rational? {
  self.raw.finite_end()
}
