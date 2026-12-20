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
fn Player::bind_score(
  self : Player,
  proposal : @local.Score,
  compiled : @mini.ScoreInfo,
) -> Cue raise CompileError {
  let tempo = @local.tempo(proposal)
  guard self.catalog().extends_layout(@local.catalog(proposal)) else {
    raise Refused(IncompatibleCatalog)
  }
  let playback = proposal.at(tempo) catch { e => raise Refused(Unfit(e)) }
  let score : Score = { tempo, info: compiled, }
  {
    player: self,
    selection: { score, playback, samples: compiled.samples(), },
  }
}

///|
/// Mini text, a frozen edit, or a programmatic `@score.Pattern` / `@song.Song`.
pub trait Source {
  fn compile_for(Self, Player) -> Cue raise CompileError
}

///|
pub impl Source for String with fn compile_for(self, player) {
  let input = @mini.PlaybackInput::text(self, catalog=player.catalog()) catch {
    e => raise Input(e)
  }
  let (proposal, compiled) = @local.compile(player.scheduler, input) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
pub impl Source for @mini.PlaybackInput with fn compile_for(self, player) {
  let (proposal, compiled) = @local.compile(player.scheduler, self) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
pub impl Source for @score.Pattern with fn compile_for(self, player) {
  let (proposal, compiled) = @local.compile_pattern(
    player.scheduler,
    self,
    player.catalog(),
  ) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
pub impl Source for @song.Song[@score.Pattern] with fn compile_for(self, player) {
  let (proposal, compiled) = @local.compile_song(
    player.scheduler,
    self,
    player.catalog(),
  ) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
pub impl Source for @song.RepeatingSong[@score.Pattern] with fn compile_for(
  self,
  player,
) {
  let RepeatingSong(song) = self
  let (proposal, compiled) = @local.compile_song(
    player.scheduler,
    song,
    repeat=true,
    player.catalog(),
  ) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
/// Compile Mini text, a frozen editor input, or a programmatic pattern/song
/// against this player's sample catalog. Neither compilation nor a refusal
/// changes the performance.
pub fn[S : Source] Player::compile(
  self : Player,
  source : S,
) -> Cue raise CompileError {
  S::compile_for(source, self)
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
  guard solo.belongs_to(self.score().info) else { return None }
  let (occurrence, section) = match part {
    None => (None, None)
    Some((id, repetition)) => {
      let parts = self.score().info.outline()
      guard parts.search_by(p => p.id == id) is Some(i) &&
        solo.used_in(section=parts[i].section) else {
        return None
      }
      (Some((i, repetition)), Some(parts[i].section))
    }
  }
  self.selection.playback
  .solo(@port.key, solo.definition(), occurrence)
  .map(playback => {
    let selection = {
      ..self.selection,
      playback,
      samples: solo.samples(section?),
    }
    { ..self, selection, }
  })
}

///|
/// Waveforms needed by this cue, restricted to its selection.
pub fn Cue::samples(self : Cue) -> ArrayView[@sound.Sample] {
  self.selection.samples
}

///|
/// Return false as soon as the loader selects another cue or changes
/// the transport state. The newer action takes precedence.
fn Cue::load_samples(self : Cue) -> Bool raise SampleError {
  let player = self.player
  guard player.missing_sample(self.selection) is Some(first) else {
    return true
  }
  guard player.load_sample is Some(_) else { raise Missing(first) }
  let session = player.session
  // Advancing even one block can change the voices admitted for replacement.
  let state = player.state()
  let position = player.scheduler.sample_counter()
  let tempo = player.tempo()
  player.reclaim_samples()
  for sample in self.samples() {
    ensure_waveform(player.context.samples(), sample, player.load_sample)
    if !physical_equal(player.session, session) ||
      player.state() != state ||
      player.scheduler.sample_counter() != position ||
      player.tempo() != tempo {
      return false
    }
  }
  true
}
