///|
/// Music an offline renderer can play. Patterns loop, songs play once,
/// and `song.repeat()` repeats the whole arrangement.
trait Playable {
  fn playback(Self) -> PlaybackSnapshot raise FitError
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
  M::playback(music)
}

///|
pub impl[O] Playable for @pattern.PatternSnapshot[@score.ScoreEvent, O] with fn playback(
  self,
) {
  guard self.looping() is Some(looping) else { raise InvalidLoopPeriod }
  { raw: @playback.PlaybackSnapshot::pattern(looping), }
}

///|
pub impl Playable for @score.Pattern with fn playback(self) {
  PlaybackSnapshot(self.snapshot())
}

///|
/// A section may contain an authored phrase or a document with source origins.
trait SongContent {
  fn arrangement(@song.Song[Self], repeat~ : Bool) -> PlaybackSnapshot
}

///|
pub impl[O] SongContent for @pattern.PatternSnapshot[@score.ScoreEvent, O] with fn arrangement(
  song,
  repeat~,
) {
  { raw: @playback.PlaybackSnapshot::song(song, from=p => p, repeat~), }
}

///|
pub impl SongContent for @score.Pattern with fn arrangement(song, repeat~) {
  {
    raw: @playback.PlaybackSnapshot::song(
      song,
      from=@score.Pattern::snapshot,
      repeat~,
    ),
  }
}

///|
pub impl[C : SongContent] Playable for @song.Song[C] with fn playback(self) {
  C::arrangement(self, repeat=false)
}

///|
pub impl[C : SongContent] Playable for @song.RepeatingSong[C] with fn playback(
  self,
) {
  C::arrangement(self.0, repeat=true)
}

///|
pub impl Playable for PlaybackSnapshot with fn playback(self) {
  self
}

///|
/// The song's requested tempo, if written. Patterns inherit the clock.
pub fn PlaybackSnapshot::bpm(self : PlaybackSnapshot) -> Double? {
  self.raw.bpm()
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

///|
/// Length of one pass of a song, including gaps, even when it repeats.
/// A pattern has independent layer periods and no arrangement duration.
pub fn PlaybackSnapshot::song_duration(
  self : PlaybackSnapshot,
) -> @time.Rational? {
  self.raw.song_duration()
}
