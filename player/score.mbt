///|
/// Immutable authored metadata. What a scheduler plays belongs to the cue.
pub struct Score {
  /// The exact transport tempo carried by this score.
  tempo : @meter.Tempo
  info : @song.SongInfo
}

///|
#derive(Eq, Debug)
pub(all) suberror CompileError {
  Source(@song.SongProblem)
  Unfit(FitError)
  IncompatibleCatalog
  /// A sound of the score makes no voices for this context.
  UnplayableSound(@palette.Sound, @moondsp.VoicePoolError)
}

///|
pub impl Show for CompileError with fn output(self, logger) {
  match self {
    Source(problem) => Show::output(problem, logger)
    Unfit(error) => Show::output(error, logger)
    IncompatibleCatalog =>
      logger.write_string(
        "the score was read with a catalog that does not match this player's sounds; read it with player.catalog()",
      )
    UnplayableSound(sound, error) =>
      Show::output(SetupError::InvalidInstrument(sound, error), logger)
  }
}

///|
/// What a score can name with `sounds` and the samples of another catalog.
fn Player::catalog_with(
  self : Player,
  sounds : @sound_bank.Sounds,
  samples_of~ : @palette.Catalog,
) -> @palette.Catalog raise CompileError {
  guard @sound_bank.extends(sounds, self.sounds) else {
    raise IncompatibleCatalog
  }
  sounds.catalog().with_samples_of(samples_of)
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
      error => raise UnplayableSound(instruments[number - 1].sound, error)
    }
  }
  specs
}

///|
fn Player::bind_score_at(
  self : Player,
  proposal : @local.Score,
  compiled : @song.SongInfo,
  tempo : @meter.Tempo,
  sounds : @sound_bank.Sounds,
  song : @song.Song?,
) -> Cue raise CompileError {
  let wanted = @local.catalog(proposal)
  // Any sample can be loaded, but a host brings only its own.
  let samples_of = match self.samples {
    Own(_) => wanted
    Host(reader) => reader.snapshot()
  }
  guard self.catalog_with(sounds, samples_of~).extends_layout(wanted) else {
    raise IncompatibleCatalog
  }
  let effects = self.effects(proposal, sounds, compiled.delay)
  let playback = proposal.at(tempo, effects~) catch { e => raise Unfit(e) }
  let score : Score = { tempo, info: compiled, }
  {
    player: self,
    selection: { score, playback, samples: compiled.samples[:], },
    compiled: proposal,
    song,
  }
}

///|
fn Player::export_window(
  self : Player,
  tempo : @meter.Tempo,
) -> @pattern.QueryWindow {
  let rate = @meter.SampleRate(self.context.sample_rate.hz) catch {
    _ => abort("player context has a validated sample rate")
  }
  let frames = @meter.BlockFrames(self.context.block_size) catch {
    _ => abort("player context has a validated block size")
  }
  let span = @meter.TickGrid(rate).block_span(frames, tempo)
  match @pattern.QueryWindow::from_span(span) {
    Some(window) => window
    None => abort("a block of at least one frame spans positive musical time")
  }
}

///|
/// Compile a `@song.Song` against this player's sound bank and sample catalog.
/// Neither compilation nor a refusal changes the performance. `sounds` are
/// added to the ones that the player was made with; without them, the cue plays
/// with those alone.
pub fn Player::compile(
  self : Player,
  song : @song.Song,
  sounds~ : @sound_bank.Sounds = self.sounds,
) -> Cue raise CompileError {
  self.compile_measured(song, sounds~).0
}

///|
/// The same, with what the song spends of the budgets that compiling decides.
pub fn Player::compile_measured(
  self : Player,
  song : @song.Song,
  sounds~ : @sound_bank.Sounds = self.sounds,
) -> (Cue, Array[@song.Spending]) raise CompileError {
  let specs = self.specs_with(sounds)
  let (proposal, compiled, spendings) = @local.compile(
    self.scheduler,
    song,
    sounds=specs,
  ) catch {
    e => raise Source(e)
  }
  (
    self.bind_score_at(
      proposal,
      compiled,
      @local.tempo(proposal),
      sounds,
      Some(song),
    ),
    spendings,
  )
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
    catalog=self.catalog_with(sounds, samples_of=self.catalog()),
    sounds=self.specs_with(sounds),
  )
  self.bind_score_at(compiled, info, @local.tempo(compiled), sounds, None)
}

///|
/// Compile an already-prepared score for a finite offline export ending at
/// `until` cycles at a fixed `tempo`, relaxing live-only loop/occurrence
/// limits while preserving runtime buffer safety.
#internal(offline_rendering)
pub fn Player::compile_for_export(
  self : Player,
  song : @song.Song,
  tempo : @meter.Tempo,
  until : @time.Rational,
) -> Cue raise CompileError {
  let window = self.export_window(tempo)
  let (proposal, compiled) = @local.compile_for_export(
    self.scheduler,
    song,
    window,
    until,
    sounds=sounds_pool_specs(self.sounds),
  ) catch {
    e => raise Source(e)
  }
  self.bind_score_at(proposal, compiled, tempo, self.sounds, Some(song))
}

///|
pub fn Score::kind(self : Score) -> ScoreKind {
  match self.info.layout {
    Loop => Pattern
    Song(_, ..) => Song
  }
}

///|
pub fn Score::bpm(self : Score) -> Double {
  self.tempo.bpm()
}

///|
pub fn Score::delay(self : Score) -> @song.DelayConfig {
  self.info.delay
}

///|
pub fn Score::master(self : Score) -> @song.MasterConfig {
  self.info.master
}

///|
pub fn Score::end(self : Score) -> @time.Rational? {
  self.info.end()
}

///|
/// Waveforms needed by this cue.
pub fn Cue::samples(self : Cue) -> ArrayView[@palette.Sample] {
  self.selection.samples
}
