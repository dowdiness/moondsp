///|
/// Immutable authored metadata. What a scheduler plays belongs to the cue.
pub struct Score {
  /// The exact transport tempo carried by this score.
  tempo : @meter.Tempo
  info : @song.SongInfo
}

///|
pub(all) suberror CompileError {
  Source(@song.SongProblem)
  Refused(AdmissionError)
}

///|
pub impl Show for CompileError with fn output(self, logger) {
  match self {
    Source(problem) => Show::output(problem, logger)
    Refused(error) => Show::output(error, logger)
  }
}

///|
/// What a score can name with `sounds`, with the samples that the player has.
fn Player::catalog_with(
  self : Player,
  sounds : @sound_bank.Sounds,
) -> @palette.Catalog raise CompileError {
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
/// A host controls its own layout. For a player with its own loader, a song
/// may append slots, but cannot reinterpret one already held by another cue.
/// Instruments and effects must always come from the supplied bank.
fn SampleCatalog::admit(
  self : SampleCatalog,
  available : @palette.Catalog,
  wanted : @palette.Catalog,
) -> SampleCatalog raise CompileError {
  if available.extends_layout(wanted) {
    return self
  }
  guard self is Growing(current) &&
    wanted.samples().length() > current.samples().length() &&
    wanted.extends_layout(current) &&
    available.with_samples_of(wanted).extends_layout(wanted) else {
    raise Refused(IncompatibleCatalog)
  }
  Growing(current.with_samples_of(wanted))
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
  let catalog = self.catalog.admit(
    self.catalog_with(sounds),
    @local.catalog(proposal),
  )
  let effects = self.effects(proposal, sounds, compiled.delay)
  let playback = proposal.at(tempo, effects~) catch {
    e => raise Refused(Unfit(e))
  }
  // Publish new slots only after every check succeeds.
  self.catalog = catalog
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
    catalog=self.catalog_with(sounds),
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
  sample : @palette.Sample,
  load : (@palette.Sample) -> Unit raise,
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
