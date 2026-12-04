///|
const PLAYBACK_MATERIAL_LIMIT = 256

///|
/// A score the player can accept: lowered material with its tempo, and who
/// answers for the work its queries do.
pub struct Score {
  priv tempo : @scheduler.Tempo
  priv snapshot : @scheduler.PlaybackSnapshot
  priv work : ScoreWork
  priv occurrences : Array[Occurrence]
}

///|
#derive(Eq, Debug)
pub(all) struct Occurrence {
  id : @identity.OccurrenceId
  section : @identity.SectionId
  span : @pattern.TimeSpan
}

///|
fn[C] occurrences_of(song : @song.Song[C]) -> Array[Occurrence] {
  song
  .occurrences()
  .iter()
  .map(o => { id: o.id(), section: o.section().id(), span: o.span(), })
  .collect()
}

///|
/// Who answers for a score's query work (ADR-0030).
priv enum ScoreWork {
  /// `Player::compile` built it from Mini input, which admitted its work for
  /// blocks spanning at most this window.
  Admitted(@pattern.QueryWindow)
  /// `pattern` or `song` built it from content that has no source text,
  /// whose work nothing bounds: the caller answers for it, as it does when it
  /// hands the scheduler a snapshot.
  CallerAnswers
}

///|
/// A pattern that plays forever at `tempo`. Its events carry event origins
/// when it was built from a tracked snapshot.
pub fn Score::pattern(
  pattern : @pattern.PlaybackPattern[@score.ScoreEvent],
  tempo~ : Tempo,
) -> Score {
  {
    work: CallerAnswers,
    tempo: tempo.value,
    snapshot: @scheduler.PlaybackSnapshot::pattern(pattern),
    occurrences: [],
  }
}

///|
/// A song at `tempo` that ends after its last occurrence, or repeats when
/// `repeat` is true. Its events carry event origins when its sections hold
/// tracked snapshots. A song always ends after its beginning: it has a part,
/// every part starts at or after 0, and every section lasts.
pub fn[C : @song.SongContent] Score::song(
  song : @song.Song[C],
  tempo~ : Tempo,
  repeat~ : Bool = false,
) -> Score {
  {
    work: CallerAnswers,
    tempo: tempo.value,
    snapshot: @scheduler.PlaybackSnapshot::song(song, repeat~),
    occurrences: occurrences_of(song),
  }
}

///|
/// A tempo a player can play: 0.001..1000 BPM.
pub struct Tempo {
  priv value : @scheduler.Tempo
}

///|
/// `bpm` beats per minute, or `TempoOutOfRange` outside 0.001..1000.
pub fn Tempo::Tempo(bpm : Double) -> Tempo raise TempoOutOfRange {
  guard @scheduler.Tempo::from_bpm(bpm) is Ok(value) else {
    raise TempoOutOfRange
  }
  { value, }
}

///|
pub fn Tempo::bpm(self : Tempo) -> Double {
  self.value.bpm()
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
pub fn Score::bpm(self : Score) -> Double {
  self.tempo.bpm()
}

///|
pub fn Score::occurrences(self : Score) -> ArrayView[Occurrence] {
  self.occurrences[:]
}

///|
pub fn Score::end(self : Score) -> @pattern.Rational? {
  self.snapshot.finite_end()
}
