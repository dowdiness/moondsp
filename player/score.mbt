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
fn Player::bind_score_at(
  self : Player,
  proposal : @local.Score,
  compiled : @mini.ScoreInfo,
  tempo : @transport.Tempo,
) -> Cue raise CompileError {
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
fn Player::bind_score(
  self : Player,
  proposal : @local.Score,
  compiled : @mini.ScoreInfo,
) -> Cue raise CompileError {
  self.bind_score_at(proposal, compiled, @local.tempo(proposal))
}

///|
fn Player::export_window(
  self : Player,
  tempo : @transport.Tempo,
) -> @pattern.QueryWindow {
  let rate = @transport.SampleRate(self.context.sample_rate().hz()) catch {
    _ => abort("player context has a validated sample rate")
  }
  let frames = @transport.BlockFrames(self.context.block_size()) catch {
    _ => abort("player context has a validated block size")
  }
  let span = @transport.Clock::at_start(tempo, rate).block_span(frames)
  match @pattern.QueryWindow::from_span(span) {
    Some(window) => window
    None => abort("a block of at least one frame spans positive musical time")
  }
}

///|
fn score_tempo(bpm : Double) -> @transport.Tempo raise CompileError {
  @transport.Tempo(bpm) catch {
    _ => raise Refused(Unfit(InvalidTempo(bpm)))
  }
}

///|
/// Whether an exportable source loops a pattern or plays a finite/repeating song.
pub(all) enum ExportLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
}

///|
fn ExportLayout::from_score(layout : @mini.ScoreLayout) -> ExportLayout {
  match layout {
    Loop => Loop
    Song(duration, repeat~) => Song(duration, repeat~)
  }
}

///|
/// Mini text, a frozen edit, or a programmatic `@score.Pattern` / `@song.Song`.
pub trait Source {
  fn compile_for(Self, Player) -> Cue raise CompileError
  fn inspect_export(Self, @sound.Catalog) -> (@transport.Tempo, ExportLayout) raise CompileError
  fn compile_for_export(Self, Player, @transport.Tempo, @time.Rational) -> Cue raise CompileError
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
pub impl Source for String with fn inspect_export(self, catalog) {
  let input = @mini.PlaybackInput::text(self, catalog~) catch {
    e => raise Input(e)
  }
  let info = @mini.inspect_input(input) catch { e => raise Source(e) }
  (score_tempo(info.bpm()), ExportLayout::from_score(info.layout()))
}

///|
pub impl Source for String with fn compile_for_export(
  self,
  player,
  tempo,
  until,
) {
  let input = @mini.PlaybackInput::text(self, catalog=player.catalog()) catch {
    e => raise Input(e)
  }
  let window = player.export_window(tempo)
  let (proposal, compiled) = @local.compile_for_export(
    player.scheduler,
    input,
    window,
    until,
  ) catch {
    e => raise Source(e)
  }
  player.bind_score_at(proposal, compiled, tempo)
}

///|
pub impl Source for @mini.PlaybackInput with fn compile_for(self, player) {
  let (proposal, compiled) = @local.compile(player.scheduler, self) catch {
    e => raise Source(e)
  }
  player.bind_score(proposal, compiled)
}

///|
pub impl Source for @mini.PlaybackInput with fn inspect_export(self, _catalog) {
  let info = @mini.inspect_input(self) catch { e => raise Source(e) }
  (score_tempo(info.bpm()), ExportLayout::from_score(info.layout()))
}

///|
pub impl Source for @mini.PlaybackInput with fn compile_for_export(
  self,
  player,
  tempo,
  until,
) {
  let window = player.export_window(tempo)
  let (proposal, compiled) = @local.compile_for_export(
    player.scheduler,
    self,
    window,
    until,
  ) catch {
    e => raise Source(e)
  }
  player.bind_score_at(proposal, compiled, tempo)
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
pub impl Source for @score.Pattern with fn inspect_export(_self, _catalog) {
  (score_tempo(@mini.DEFAULT_BPM), Loop)
}

///|
pub impl Source for @score.Pattern with fn compile_for_export(
  self,
  player,
  tempo,
  until,
) {
  let window = player.export_window(tempo)
  let (proposal, compiled) = @local.compile_pattern_for_export(
    player.scheduler,
    self,
    player.catalog(),
    window,
    until,
  ) catch {
    e => raise Source(e)
  }
  player.bind_score_at(proposal, compiled, tempo)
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
pub impl Source for @song.Song[@score.Pattern] with fn inspect_export(
  self,
  _catalog,
) {
  (
    score_tempo(self.bpm().unwrap_or(@mini.DEFAULT_BPM)),
    Song(self.duration(), repeat=false),
  )
}

///|
pub impl Source for @song.Song[@score.Pattern] with fn compile_for_export(
  self,
  player,
  tempo,
  until,
) {
  let window = player.export_window(tempo)
  let (proposal, compiled) = @local.compile_song_for_export(
    player.scheduler,
    self,
    player.catalog(),
    window,
    until,
  ) catch {
    e => raise Source(e)
  }
  player.bind_score_at(proposal, compiled, tempo)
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
pub impl Source for @song.RepeatingSong[@score.Pattern] with fn inspect_export(
  self,
  _catalog,
) {
  let RepeatingSong(song) = self
  (
    score_tempo(song.bpm().unwrap_or(@mini.DEFAULT_BPM)),
    Song(song.duration(), repeat=true),
  )
}

///|
pub impl Source for @song.RepeatingSong[@score.Pattern] with fn compile_for_export(
  self,
  player,
  tempo,
  until,
) {
  let RepeatingSong(song) = self
  let window = player.export_window(tempo)
  let (proposal, compiled) = @local.compile_song_for_export(
    player.scheduler,
    song,
    repeat=true,
    player.catalog(),
    window,
    until,
  ) catch {
    e => raise Source(e)
  }
  player.bind_score_at(proposal, compiled, tempo)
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
/// Compile a source for a finite offline export ending at `until` cycles at a
/// fixed `tempo`, relaxing live-only loop/occurrence limits while preserving
/// runtime buffer safety.
#internal(offline_rendering)
pub fn[S : Source] Player::compile_for_export(
  self : Player,
  source : S,
  tempo : @transport.Tempo,
  until : @time.Rational,
) -> Cue raise CompileError {
  S::compile_for_export(source, self, tempo, until)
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
