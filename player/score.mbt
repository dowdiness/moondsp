///|
const PLAYBACK_MATERIAL_LIMIT = 256

///|
/// A score the player can accept: lowered material with its tempo, and who
/// answers for the work its queries do.
pub struct Score {
  priv tempo : @transport.Tempo
  priv delay : @mini.DelayConfig
  priv master : @mini.MasterConfig
  priv snapshot : @scheduler.PlaybackSnapshot
  priv work : ScoreWork
}

///|
/// Who answers for a score's query work (ADR-0030).
priv enum ScoreWork {
  /// `from_mini` built it from Mini material whose work fits blocks spanning
  /// at most this window.
  Admitted(@pattern.QueryWindow, @sound.Catalog)
  /// `pattern` or `song` built it from content that has no source text,
  /// whose work nothing bounds: the caller answers for it, as it does when it
  /// hands the scheduler a snapshot.
  CallerAnswers
}

///|
/// What a Mini source plays, at the tempo it declares.
pub fn Score::from_mini(
  playable : @mini.Playable,
) -> Score raise @transport.TempoOutOfRange {
  let snapshot = match playable.material() {
    Loop(looping) => @scheduler.PlaybackSnapshot::pattern(looping)
    Song(song, repeat) => @scheduler.PlaybackSnapshot::song(song, repeat~)
  }
  {
    tempo: @transport.Tempo(playable.bpm()),
    delay: playable.delay(),
    master: playable.master(),
    snapshot,
    work: Admitted(playable.window(), playable.catalog),
  }
}

///|
/// A pattern that plays forever at `tempo`. Its events carry event origins
/// when it was built from a tracked snapshot.
pub fn[O : @scheduler.PlaybackOrigin] Score::pattern(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, O],
  tempo~ : @transport.Tempo,
) -> Score {
  {
    work: CallerAnswers,
    tempo,
    delay: @mini.DelayConfig::default(),
    master: @mini.MasterConfig::default(),
    snapshot: @scheduler.PlaybackSnapshot::pattern(pattern),
  }
}

///|
/// A song at `tempo` that ends after its last occurrence, or repeats when
/// `repeat` is true. Its events carry event origins when its sections hold
/// tracked snapshots. A song always ends after its beginning: it has a part,
/// every part starts at or after 0, and every section lasts.
pub fn[C : @scheduler.PlaybackSongContent] Score::song(
  song : @song.Song[C],
  tempo~ : @transport.Tempo,
  repeat~ : Bool = false,
) -> Score {
  {
    work: CallerAnswers,
    tempo,
    delay: @mini.DelayConfig::default(),
    master: @mini.MasterConfig::default(),
    snapshot: @scheduler.PlaybackSnapshot::song(song, repeat~),
  }
}

///|
pub fn Score::kind(self : Score) -> ScoreKind {
  if self.snapshot.is_song() {
    Song
  } else {
    Pattern
  }
}

///|
/// The exact transport tempo carried by this score.
pub fn Score::tempo(self : Score) -> @transport.Tempo {
  self.tempo
}

///|
pub fn Score::bpm(self : Score) -> Double {
  self.tempo.bpm()
}

///|
pub fn Score::delay(self : Score) -> @mini.DelayConfig {
  self.delay
}

///|
pub fn Score::master(self : Score) -> @mini.MasterConfig {
  self.master
}

///|
pub fn Score::end(self : Score) -> @time.Rational? {
  self.snapshot.finite_end()
}
