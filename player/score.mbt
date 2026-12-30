///|
/// Immutable authored metadata. The bound executable belongs to the cue.
pub struct Score {
  /// The exact transport tempo carried by this score.
  tempo : @transport.Tempo
  info : @mini.ScoreInfo
}

///|
pub(all) suberror CompileError {
  Input(@mini.DraftEditError)
  Source(@mini.SourceProblem)
  Refused(AdmissionError)
}

///|
pub impl Show for CompileError with fn output(self, logger) {
  match self {
    Input(IdentityExhausted) =>
      logger.write_string("no more source identities are available")
    Input(InvalidEdit(message)) => logger.write_string(message)
    Input(WrongBase) =>
      logger.write_string("the edit belongs to another version of the source")
    Source(problem) => Show::output(problem, logger)
    Refused(error) => Show::output(error, logger)
  }
}

///|
/// What a score can name with `sounds`, with the samples that the player has.
pub fn Player::catalog_with(
  self : Player,
  sounds : @sound_bank.Sounds,
) -> @sound.Catalog raise CompileError {
  guard @sound_bank.extends(sounds, self.sounds) else {
    raise Refused(IncompatibleCatalog)
  }
  sounds.catalog().with_samples_of(self.catalog())
}

///|
/// What the scheduler plays for `sounds`. It plays its own already, so only those that
/// were added can be ones that it cannot play.
fn Player::specs_with(
  self : Player,
  sounds : @sound_bank.Sounds,
) -> ReadOnlyArray[@scheduler.PoolSpec] raise CompileError {
  let specs = sounds_pool_specs(sounds)
  let instruments = sounds.catalog().instruments()
  for number in (1 + @sound_bank.voices(self.sounds).length())..<specs.length() {
    specs[number].check(self.context) catch {
      error =>
        raise Refused(UnplayableSound(instruments[number - 1].sound, error))
    }
  }
  specs
}

///|
fn Player::bind_score_at(
  self : Player,
  proposal : @local.Score,
  compiled : @mini.ScoreInfo,
  tempo : @transport.Tempo,
  sounds : @sound_bank.Sounds,
) -> Cue raise CompileError {
  guard self.catalog_with(sounds).extends_layout(@local.catalog(proposal)) else {
    raise Refused(IncompatibleCatalog)
  }
  let places = self.places(proposal, sounds)
  let playback = proposal.at(tempo, places~) catch {
    e => raise Refused(Unfit(e))
  }
  let score : Score = { tempo, info: compiled, }
  {
    player: self,
    selection: { score, playback, samples: compiled.samples(), },
    compiled: proposal,
  }
}

///|
fn Player::bind_score(
  self : Player,
  proposal : @local.Score,
  compiled : @mini.ScoreInfo,
  sounds : @sound_bank.Sounds,
) -> Cue raise CompileError {
  self.bind_score_at(proposal, compiled, @local.tempo(proposal), sounds)
}

///|
fn Player::export_window(
  self : Player,
  tempo : @transport.Tempo,
) -> @pattern.QueryWindow {
  let rate = @transport.SampleRate(self.context.sample_rate.hz) catch {
    _ => abort("player context has a validated sample rate")
  }
  let frames = @transport.BlockFrames(self.context.block_size) catch {
    _ => abort("player context has a validated block size")
  }
  let span = @transport.Clock::at_start(tempo, rate).block_span(frames)
  match @pattern.QueryWindow::from_span(span) {
    Some(window) => window
    None => abort("a block of at least one frame spans positive musical time")
  }
}

///|
/// Mini text, a frozen edit, or a programmatic `@score.Pattern` / `@song.Song`.
pub trait Source {
  fn prepare(Self, @sound.Catalog) -> @mini.PreparedScore raise CompileError
}

///|
pub impl Source for String with fn prepare(self, catalog) {
  let input = @mini.PlaybackInput::text(self, catalog~) catch {
    e => raise Input(e)
  }
  @mini.PreparedScore::from_input(input) catch {
    e => raise Source(e)
  }
}

///|
pub impl Source for @mini.PlaybackInput with fn prepare(self, _catalog) {
  @mini.PreparedScore::from_input(self) catch {
    e => raise Source(e)
  }
}

///|
pub impl Source for @score.Pattern with fn prepare(self, catalog) {
  @mini.PreparedScore::from_pattern(self, catalog~) catch {
    e => raise Source(e)
  }
}

///|
pub impl Source for @song.Song[@score.Pattern] with fn prepare(self, catalog) {
  @mini.PreparedScore::from_song(self, catalog~) catch {
    e => raise Source(e)
  }
}

///|
pub impl Source for @song.RepeatingSong[@score.Pattern] with fn prepare(
  self,
  catalog,
) {
  let RepeatingSong(song) = self
  @mini.PreparedScore::from_song(song, repeat=true, catalog~) catch {
    e => raise Source(e)
  }
}

///|
/// Compile Mini text, a frozen editor input, or a programmatic pattern/song
/// against this player's sample catalog. Neither compilation nor a refusal
/// changes the performance. `sounds` are those of the text, added to the ones that the
/// player was made with; without them, the cue plays with those alone.
pub fn[S : Source] Player::compile(
  self : Player,
  source : S,
  sounds~ : @sound_bank.Sounds = self.sounds,
) -> Cue raise CompileError {
  self.compile_measured(source, sounds~).0
}

///|
/// The same, with what the score spends of the budgets that compiling decides.
pub fn[S : Source] Player::compile_measured(
  self : Player,
  source : S,
  sounds~ : @sound_bank.Sounds = self.sounds,
) -> (Cue, Array[@mini.Spending]) raise CompileError {
  let prepared = S::prepare(source, self.catalog_with(sounds))
  let specs = self.specs_with(sounds)
  let (proposal, compiled, spendings) = @local.compile(
    self.scheduler,
    prepared,
    sounds=specs,
  ) catch {
    e => raise Source(e)
  }
  (self.bind_score(proposal, compiled, sounds), spendings)
}

///|
/// The compiled score as numbers, for `Player::cue_from_words` of another instance of this
/// program. The sounds are not in it.
#internal(two_instances)
pub fn Cue::words(self : Cue) -> FixedArray[Int32] {
  @local.words(self.compiled, self.selection.score.info)
}

///|
/// The cue that gave these `words` elsewhere. The player there has to have the format and
/// the samples of this one, and `sounds` the same text. Its score has no outline and no
/// warnings. Refuses what depends on this player, as `compile` does.
#internal(two_instances)
pub fn Player::cue_from_words(
  self : Player,
  words : FixedArray[Int32],
  sounds~ : @sound_bank.Sounds = self.sounds,
) -> Cue raise CompileError {
  let (compiled, info) = @local.from_words(
    self.scheduler,
    words,
    catalog=self.catalog_with(sounds),
    sounds=self.specs_with(sounds),
  )
  self.bind_score(compiled, info, sounds)
}

///|
/// Compile an already-prepared score for a finite offline export ending at
/// `until` cycles at a fixed `tempo`, relaxing live-only loop/occurrence
/// limits while preserving runtime buffer safety.
#internal(offline_rendering)
pub fn Player::compile_prepared_for_export(
  self : Player,
  prepared : @mini.PreparedScore,
  tempo : @transport.Tempo,
  until : @time.Rational,
) -> Cue raise CompileError {
  let window = self.export_window(tempo)
  let (proposal, compiled, _) = @local.compile_for_export(
    self.scheduler,
    prepared,
    window,
    until,
    sounds=sounds_pool_specs(self.sounds),
  ) catch {
    e => raise Source(e)
  }
  self.bind_score_at(proposal, compiled, tempo, self.sounds)
}

///|
pub fn Score::kind(self : Score) -> ScoreKind {
  match self.info.layout() {
    Loop => Pattern
    Song(_, ..) => Song
  }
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
/// Waveforms needed by this cue.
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
  guard player.missing_samples is Loaded(load) else { raise Missing(first) }
  let session = player.session
  // Advancing even one block can change the voices admitted for replacement.
  let state = player.state()
  let position = player.scheduler.sample_counter()
  let tempo = player.tempo()
  player.reclaim_samples()
  for sample in self.samples() {
    ensure_waveform(player.context.samples, sample, load)
    if !physical_equal(player.session, session) ||
      player.state() != state ||
      player.scheduler.sample_counter() != position ||
      player.tempo() != tempo {
      return false
    }
  }
  true
}

///|
/// The store is the source of truth. A loader can report success after
/// writing the wrong slot, or after forgetting to commit the waveform.
fn ensure_waveform(
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
  load : (@sound.Sample) -> Unit raise,
) -> Unit raise SampleError {
  let id = sample.sound.slot
  if store.has(id~) {
    return
  }
  load(sample) catch {
    reason => raise LoadFailed(sample, reason)
  }
  guard store.has(id~) else { raise NotInstalled(sample) }
}
