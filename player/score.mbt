///|
/// Immutable authored metadata. The bound executable belongs to the cue.
pub struct Score {
  priv tempo : @transport.Tempo
  info : @mini.ScoreInfo
}

///|
pub(all) suberror CompileError {
  Input(@mini.DraftEditError)
  Source(@mini.SourceProblem)
  Refused(AdmissionError)
}

///|
pub fn CompileError::message(self : CompileError) -> String {
  match self {
    Input(IdentityExhausted) => "no more source identities are available"
    Input(InvalidEdit(message)) => message
    Input(WrongBase) => "the edit belongs to another version of the source"
    Source(problem) => problem.to_string()
    Refused(error) => error.message()
  }
}

///|
/// Mini text or a frozen edit with its original source identities.
trait Source {
  fn input(Self, @sound.Catalog) -> @mini.PlaybackInput raise @mini.DraftEditError
}

///|
pub impl Source for String with fn input(self, catalog) {
  @mini.PlaybackInput::text(self, catalog~)
}

///|
pub impl Source for @mini.PlaybackInput with fn input(self, _) {
  self
}

///|
/// Compile Mini text against this player's sample catalog, or bind a frozen
/// editor input. Neither compilation nor a refusal changes the performance.
pub fn[S : Source] Player::compile(
  self : Player,
  source : S,
) -> Cue raise CompileError {
  let catalog = self.catalog()
  let input = S::input(source, catalog) catch { e => raise Input(e) }
  let (proposal, compiled) = @local.compile(self.scheduler, input) catch {
    e => raise Source(e)
  }
  let tempo = @local.tempo(proposal)
  guard catalog.extends_layout(@local.catalog(proposal)) else {
    raise Refused(IncompatibleCatalog)
  }
  let playback = proposal.at(tempo) catch { e => raise Refused(Unfit(e)) }
  let score : Score = { tempo, info: compiled, }
  { player: self, score, playback, }
}

///|
pub fn Score::kind(self : Score) -> ScoreKind {
  match self.info.layout() {
    Loop => Pattern
    Song(_, ..) => Song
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
  self.info.delay()
}

///|
pub fn Score::master(self : Score) -> @mini.MasterConfig {
  self.info.master()
}

///|
pub fn Score::end(self : Score) -> @time.Rational? {
  self.info.end()
}

///|
/// A projection of this compiled score. Repetition numbers start at one.
/// A foreign definition, unknown part or invalid repetition has no cue.
pub fn Cue::solo(
  self : Cue,
  solo : @mini.Solo,
  part? : (@identity.OccurrenceId, Int64),
) -> Cue? {
  guard solo.belongs_to(self.score.info) else { return None }
  let occurrence = match part {
    None => None
    Some((id, repetition)) => {
      let parts = self.score.info.outline()
      guard parts.search_by(p => p.id == id) is Some(i) &&
        solo.used_in(section=parts[i].section) else {
        return None
      }
      Some((i, repetition))
    }
  }
  self.playback
  .solo(@port.key, solo.definition(), occurrence)
  .map(playback => { ..self, playback, })
}
