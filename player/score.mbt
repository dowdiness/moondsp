///|
const PLAYBACK_MATERIAL_LIMIT = 256

///|
/// A score the player can accept: lowered material with its tempo, and who
/// answers for the work its queries do.
pub struct Score {
  priv tempo : @transport.Tempo
  priv delay : @mini.DelayConfig
  priv master : @mini.MasterConfig
  priv source : ScoreSource
}

///|
/// Who answers for a score's query work (ADR-0030).
priv enum ScoreSource {
  Admitted(@local.Score)
  /// `pattern` or `song` built it from content that has no source text,
  /// whose work nothing bounds: the caller answers for it, as it does when it
  /// hands the scheduler a snapshot.
  CallerAnswers(@scheduler.PlaybackSnapshot)
}

///|
pub(all) suberror CompileError {
  Source(@mini.SourceProblem)
  Refused(AdmissionError)
}

///|
pub fn CompileError::message(self : CompileError) -> String {
  match self {
    Source(problem) => problem.to_string()
    Refused(error) => error.message()
  }
}

///|
pub fn Player::compile(
  self : Player,
  input : @mini.PlaybackInput,
) -> Cue raise CompileError {
  let (proposal, compiled) = @local.compile(self.scheduler, input) catch {
    e => raise Source(e)
  }
  let tempo = @local.tempo(proposal)
  let m = proposal
  guard self.catalog().extends_layout(@local.catalog(m)) else {
    raise Refused(IncompatibleCatalog)
  }
  let playback = proposal.at(tempo) catch { e => raise Refused(Unfit(e)) }
  let score : Score = {
    tempo,
    delay: compiled.delay,
    master: compiled.master,
    source: Admitted(m),
  }
  { player: self, score, playback, }
}

///|
pub struct Content {
  priv snapshot : @scheduler.PlaybackSnapshot
  priv tempo : @transport.Tempo
}

///|
/// A pattern that plays forever at `tempo`. Its events carry event origins
/// when it was built from a tracked snapshot.
pub fn[O : @scheduler.PlaybackOrigin] Content::pattern(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, O],
  tempo~ : @transport.Tempo,
) -> Content {
  { tempo, snapshot: @scheduler.PlaybackSnapshot::pattern(pattern), }
}

///|
/// A song at `tempo` that ends after its last occurrence, or repeats when
/// `repeat` is true. Its events carry event origins when its sections hold
/// tracked snapshots. A song always ends after its beginning: it has a part,
/// every part starts at or after 0, and every section lasts.
pub fn[C : @scheduler.PlaybackSongContent] Content::song(
  song : @song.Song[C],
  tempo~ : @transport.Tempo,
  repeat~ : Bool = false,
) -> Content {
  { tempo, snapshot: @scheduler.PlaybackSnapshot::song(song, repeat~), }
}

///|
pub fn Score::kind(self : Score) -> ScoreKind {
  match self.source {
    Admitted(m) => if @local.song(m) { Song } else { Pattern }
    CallerAnswers(s) => if s.is_song() { Song } else { Pattern }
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
  match self.source {
    Admitted(m) => @local.ending(m)
    CallerAnswers(s) => s.finite_end()
  }
}
