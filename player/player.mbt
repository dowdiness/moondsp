///|
/// The output gain of every player that is not told another one. It is written nowhere
/// else, so a score is as loud in the editor as in a file.
const OUTPUT_GAIN : Float = 0.3

///|
/// Which sample each slot of the store is.
priv enum SampleCatalog {
  /// The host says it.
  Host(&@palette.CatalogReader)
  /// The scores say it. Each can add samples to those before.
  Growing(@palette.Catalog)
}

///|
/// The player of one performance: it accepts scores, plays, pauses and ends
/// them, and renders blocks of stereo audio. It knows no platform; the
/// worker of a page and an offline renderer drive it the same way.
struct Player {
  mut catalog : SampleCatalog
  /// Those it is made with. A cue can bring more.
  sounds : @sound_bank.Sounds
  scheduler : @scheduler.PatternScheduler
  mark_samples : () -> Unit
  missing_samples : MissingSamples
  context : @moondsp.DspContext
  bus : @master.Bus
  mut gain : Float
  mut session : Session
  end : @scheduler.EndPosition
  mut last_sanitized_count : Int32
  mut output_frames : Int32
  mut cut_ticks : Int64
}

///|
/// What a player does when a cue needs a waveform that its store does not have.
pub(all) enum MissingSamples {
  /// `Cue::start`, `Cue::replace` and `Player::play` raise `Missing`.
  Refused
  /// `Cue::start` and `Cue::replace` have it loaded into the store.
  Loaded((@palette.Sample) -> Unit raise)
  /// Its notes are silent. The host brings it while the score plays, and the notes
  /// that start later are heard.
  Silent
}

///|
/// A player whose drums, instruments and samples sound as `sounds` says,
/// rendering in `ctx`'s format and reading samples from its store. Raises
/// which sound makes no voice pool, or that the scheduler cannot run that
/// format. Neither process nor transport ever calls the function of
/// `missing_samples=Loaded(..)`.
///
/// With `Loaded` and no host catalog, each successful compilation can append
/// samples to this player's catalog. The slots remain assigned for its lifetime.
///
/// The store in `ctx` must belong to the catalog: it knows a waveform only by
/// `Sound.slot`, so one filled for another catalog plays the wrong recordings.
pub fn Player::Player(
  ctx : @moondsp.DspContext,
  sounds : @sound_bank.Sounds,
  catalog? : &@palette.CatalogReader,
  missing_samples~ : MissingSamples = Refused,
) -> Player raise SetupError {
  let catalog : SampleCatalog = match catalog {
    None if missing_samples is Loaded(_) => Growing(sounds.catalog())
    None => Host(sounds.catalog())
    Some(reader) => {
      // Every instrument needs a voice, so the catalog can add only samples.
      let (given, own) = (reader.snapshot(), sounds.catalog())
      guard given.extends_layout(own) &&
        given.instruments().length() == own.instruments().length() else {
        raise IncompatibleCatalog
      }
      Host(reader)
    }
  }
  let scheduler = @scheduler.PatternScheduler(
    @port.key,
    tempo=default_tempo,
    ctx~,
    sounds=sounds_pool_specs(sounds),
  ) catch {
    UnplayableSound(number, error) =>
      raise sounds_unplayable(sounds, number, error)
    error => raise Scheduler(error)
  }
  {
    catalog,
    sounds,
    scheduler,
    mark_samples: () => scheduler.voices(0).mark_samples(),
    missing_samples,
    context: ctx,
    bus: @master.Bus(ctx, @moondsp.Bpm::assume_valid(@meter.DEFAULT_BPM)),
    gain: OUTPUT_GAIN,
    session: Empty,
    end: @scheduler.EndPosition(),
    last_sanitized_count: 0,
    output_frames: ctx.block_size,
    cut_ticks: 0L,
  }
}

///|
/// Those that it was made with.
pub fn Player::sounds(self : Player) -> @sound_bank.Sounds {
  self.sounds
}

///|
pub fn Player::catalog(self : Player) -> @palette.Catalog {
  match self.catalog {
    Host(reader) => reader.snapshot()
    Growing(catalog) => catalog
  }
}

///|
pub fn Player::block_size(self : Player) -> Int32 {
  self.context.block_size
}

///|
/// The output rate of the playback clock.
pub fn Player::sample_rate(self : Player) -> @meter.SampleRate {
  self.scheduler.sample_rate()
}

///|
pub impl @cuts.Cursor for Player with fn excess(self) {
  self.cut_ticks
}

///|
pub impl @cuts.Cursor for Player with fn commit(self, span) {
  if self.session is Selected(phase=Playing | Ended, ..) {
    self.cut_ticks = span.excess
  }
}

///|
pub fn Player::sample_at(
  self : Player,
  score : Score,
  position : @time.Rational,
) -> Int64? {
  let clock = @transport.Clock::at_start(
    score.tempo,
    self.scheduler.sample_rate(),
  )
  guard @meter.reachable(position) is Some(position) else { return None }
  Some(clock.sample_at(position))
}

///|
/// Reclaim replaced waveforms no sounding sampler voice reads. Call before
/// loading a waveform into this player's context store (ADR-0026). Allocates
/// nothing; the pool stays private to the player.
pub fn Player::reclaim_samples(self : Player) -> Unit {
  let store = self.context.samples
  store.scan(self.mark_samples)
}

///|
priv enum Session {
  Empty
  Selected(mut selection~ : Selection, mut phase~ : Phase)
  Fault(FaultReason)
}

///|
priv enum Phase {
  Ready
  Playing
  Paused
  Ended
}

///|
fn Phase::continues_on_replace(self : Phase) -> Bool {
  match self {
    Playing | Paused => true
    Ready | Ended => false
  }
}

///|
/// Kind of an accepted score.
#derive(Eq, Debug)
pub enum ScoreKind {
  Pattern
  Song
}

///|
/// Why a player went into Fault.
#derive(Eq, Debug)
pub enum FaultReason {
  /// The transport's range ran out while rendering.
  TransportExhausted
}

///|
#derive(Eq, Debug)
pub enum PlayState {
  Empty
  Ready
  Playing
  Paused
  Ended
  Fault
}

///|
/// Why `Player(ctx, sounds)` refuses.
#non_exhaustive
#derive(Eq, Debug)
pub suberror SetupError {
  Scheduler(@scheduler.SetupError)
  /// An instrument's patch makes no voice pool for this context.
  InvalidInstrument(@palette.Sound, @moondsp.VoicePoolError)
  /// The sampler's patch makes no voice pool for this context.
  InvalidSampler(@moondsp.VoicePoolError)
  /// The supplied catalog reader does not match this sound bank's instruments.
  IncompatibleCatalog
}

///|
pub impl Show for SetupError with fn output(self, logger) {
  match self {
    Scheduler(error) => Show::output(error, logger)
    InvalidInstrument(instrument, error) =>
      logger.write_string(
        "the \{instrument.name()} instrument makes no voice pool: \{error}",
      )
    InvalidSampler(error) =>
      logger.write_string("the sampler makes no voice pool: \{error}")
    IncompatibleCatalog =>
      logger.write_string(
        "the supplied catalog does not match this sound bank's instruments; derive it from sounds.catalog()",
      )
  }
}

///|
pub using @scheduler {
  MAX_BINDING_DEPTH,
  type FitError,
  type Onset,
  type OnsetPlayback,
  type SampleError,
  type SampleSlice,
}

///|
#derive(Eq, Debug)
pub suberror AdmissionError {
  Unfit(FitError)
  IncompatibleCatalog
  /// A sound of the score makes no voices for this context.
  UnplayableSound(@palette.Sound, @moondsp.VoicePoolError)
}

///|
pub impl Show for AdmissionError with fn output(self, logger) {
  match self {
    Unfit(error) => Show::output(error, logger)
    UnplayableSound(sound, error) =>
      Show::output(SetupError::InvalidInstrument(sound, error), logger)
    IncompatibleCatalog =>
      logger.write_string(
        "the score was read with a catalog that does not match this player's sounds; read it with player.catalog()",
      )
  }
}

///|
#derive(Debug)
pub suberror ReplaceError {
  RestartRequired
  PlaybackChanged
  Sample(SampleError)
  EvaluationLimit
  Faulted(FaultReason)
}

///|
pub impl Show for ReplaceError with fn output(self, logger) {
  match self {
    RestartRequired =>
      logger.write_string("song layout changed; restart required")
    PlaybackChanged =>
      logger.write_string("playback changed before this score was ready")
    Sample(error) => Show::output(error, logger)
    EvaluationLimit =>
      logger.write_string(
        "live voices and new score exceed the control evaluation budget",
      )
    Faulted(reason) => Show::output(reason, logger)
  }
}

///|
#derive(Eq, Debug)
pub suberror PlayError {
  NoSong
  MissingSample(@palette.Sample)
  Faulted(FaultReason)
}

///|
pub impl Show for PlayError with fn output(self, logger) {
  match self {
    NoSong => logger.write_string("start a cue before resuming playback")
    MissingSample(sample) => Show::output(SampleError::Missing(sample), logger)
    Faulted(reason) => Show::output(reason, logger)
  }
}

///|
pub impl Show for FaultReason with fn output(self, logger) {
  match self {
    TransportExhausted => logger.write_string("transport range exhausted")
  }
}

///|
fn Player::score(self : Player) -> Score? {
  match self.session {
    Selected(selection~, ..) => Some(selection.score)
    _ => None
  }
}

///|
pub fn Player::query_window(self : Player) -> @pattern.QueryWindow {
  self.scheduler.max_query_window()
}

///|
/// What a cue plays. The player keeps this value so the active session has no
/// reference back to the player.
#valtype
priv struct Selection {
  score : Score
  playback : @scheduler.PlayableScore
  /// The score's waveforms, listed once because `Player::transport` checks them
  /// and must not allocate.
  samples : ArrayView[@palette.Sample]
}

///|
pub struct Cue {
  /// The player this cue controls, including after another cue takes over.
  player : Player
  priv selection : Selection
  /// What was compiled, for `Cue::words`.
  priv compiled : @local.Score
  /// Only a locally compiled cue knows the ranges needed for a short lead.
  priv song : @song.Song?
}

///|
pub fn Cue::score(self : Cue) -> Score {
  self.selection.score
}

///|
/// The same cue at another tempo, from its start on.
pub fn Cue::with_tempo(self : Cue, tempo : @meter.Tempo) -> Cue raise FitError {
  let { score, playback, .. } = self.selection
  let selection = {
    ..self.selection,
    score: { ..score, tempo, },
    playback: playback.with_tempo(tempo),
  }
  { ..self, selection, }
}

///|
#derive(Debug)
pub suberror StartError {
  Faulted(FaultReason)
  PlaybackChanged
  Sample(SampleError)
}

///|
pub impl Show for StartError with fn output(self, logger) {
  match self {
    Faulted(reason) => Show::output(reason, logger)
    PlaybackChanged =>
      logger.write_string("playback changed before this score was ready")
    Sample(error) => Show::output(error, logger)
  }
}

///|
/// The first waveform that has to be there before the score is played. A host can populate
/// or clear its store between compilation and play.
fn Player::missing_sample(
  self : Player,
  selection : Selection,
) -> @palette.Sample? {
  guard !(self.missing_samples is Silent) else { return None }
  let store = self.context.samples
  for sample in selection.samples {
    if !store.has(id=sample.sound.slot) {
      return Some(sample)
    }
  }
  None
}

///|
fn Cue::check_start(self : Cue) -> Unit raise StartError {
  if self.player.session is Fault(reason) {
    raise Faulted(reason)
  }
  let current = self.load_samples() catch { error => raise Sample(error) }
  guard current else { raise PlaybackChanged }
}

///|
/// `None` if `between` changed what plays, which this exchange does not replace.
fn Cue::exchange(self : Cue, between : () -> Unit) -> @scheduler.Exchange? {
  let session = self.player.session
  let exchange = self.selection.playback.exchange(between~)
  if physical_equal(self.player.session, session) {
    Some(exchange)
  } else {
    None
  }
}

///|
/// Restart this cue on its player at sample zero and its authored tempo, with its
/// sounds. Allocates, so not on the audio thread.
/// If the loader or `between` changes playback, leave that change in place and raise
/// `PlaybackChanged`. `between` is as in `Cue::replace`.
///
/// From the frame `until` on no note starts: the player is `Ended`, and what sounds rings
/// out. A score that takes over before then ends there too.
pub fn Cue::start(
  self : Cue,
  until? : Int64,
  between~ : () -> Unit = () => (),
) -> Unit raise StartError {
  self.check_start()
  self.start_from(0L, until, between)
}

///|
/// Start at the sample `from`, a multiple of the block, without the notes that started
/// before.
fn Cue::start_from(
  self : Cue,
  from : Int64,
  until : Int64?,
  between : () -> Unit,
) -> Unit raise StartError {
  guard self.exchange(between) is Some(exchange) else { raise PlaybackChanged }
  exchange.start(from~, until?)
  let { player, selection: { playback, .. }, .. } = self
  player.reset_mix(self.score())
  self.select(if playback.capture_end(player.end) { Ended } else { Playing })
}

///|
fn stereo_delay(config : @song.DelayConfig) -> @moondsp.StereoDelayConfig {
  let { left_beats, right_beats, feedback, damping, } = config
  @moondsp.StereoDelayConfig(left_beats~, right_beats~, feedback~, damping~) catch {
    _ =>
      abort("song DelayConfig invariant guarantees a valid StereoDelayConfig")
  }
}

///|
/// Apply the authored mix at the effective tempo of this performance.
fn apply_mix(
  bus : @master.Bus,
  score : @song.SongInfo,
  tempo : @meter.Tempo,
) -> Unit {
  bus.delay.configure(
    stereo_delay(score.delay),
    bpm=@moondsp.Bpm::assume_valid(tempo.bpm()),
  )
  let config = score.master
  let dynamics_config = @moondsp.MasterDynamicsConfig::glue(
    drive=config.drive,
    compression=config.compression,
  ) catch {
    _ =>
      abort(
        "song MasterConfig invariant guarantees a valid MasterDynamicsConfig",
      )
  }
  bus.dynamics.configure(dynamics_config)
}

///|
/// A cue starts a new local selection. The host can make another selection
/// during a load, so the session itself identifies the command's base.
/// Transport commands keep their existing session and only update its phase.
fn Cue::select(self : Cue, phase : Phase) -> Unit {
  let player = self.player
  match player.session {
    Empty | Selected(..) =>
      player.session = Selected(selection=self.selection, phase~)
    Fault(_) => abort("faulted player cannot select a score")
  }
}

///|
fn Player::reset_mix(self : Player, score : Score) -> Unit {
  self.cut_ticks = 0L
  self.bus.reset()
  apply_mix(self.bus, score.info, self.scheduler.tempo())
}

///|
/// Make this cue the player's score, with its sounds, without starting or rewinding the
/// performance. Notes that sound are played to their end as they started, and those that
/// start later sound as the cue says. An effect whose call nobody touched since the score
/// that plays goes on, and the others ring out by that score.
///
/// Playing and Paused continue with it; a song arranged differently (another set of
/// occurrences, starts, lengths or repetition, or a switch between pattern and song)
/// raises `RestartRequired`. Empty and Ready become Ready. Ended keeps its position, and
/// the next `play` starts this cue. The player checks the layout and evaluation limits
/// before requesting waveforms. A loader that changes the performance cancels the
/// replacement with `PlaybackChanged`. Whatever it raises, nothing has changed.
///
/// `between` is called after each sound and each effect that had to be made. The host can
/// render in it, so that the music does not wait for all of them. The change is heard as
/// a whole, from the first sample after the last call.
/// Allocates, so not on the audio thread.
pub fn Cue::replace(
  self : Cue,
  between~ : () -> Unit = () => (),
) -> Unit raise ReplaceError {
  let player = self.player
  guard self.exchange(between) is Some(exchange) else { raise PlaybackChanged }
  let phase = match player.session {
    Empty => Phase::Ready
    Selected(phase~, ..) => phase
    Fault(reason) => raise Faulted(reason)
  }
  let change = if phase.continues_on_replace() {
    Some(
      @local.replacement(exchange) catch {
        ArrangementChanged => raise RestartRequired
        EvaluationLimit => raise ReplaceError::EvaluationLimit
      },
    )
  } else {
    None
  }
  let current = self.load_samples() catch { error => raise Sample(error) }
  guard current else { raise PlaybackChanged }
  if change is Some(change) {
    guard change.commit() else { raise PlaybackChanged }
    apply_mix(player.bus, self.score().info, player.scheduler.tempo())
  } else {
    exchange.take()
  }
  self.select(phase)
}

///|
fn Player::transport(self : Player, playing~ : Bool) -> PlayError? {
  match self.session {
    Empty => Some(NoSong)
    Fault(reason) => Some(Faulted(reason))
    Selected(selection~, phase=Paused | Ready | Ended) if playing &&
      self.missing_sample(selection) is Some(sample) =>
      Some(MissingSample(sample))
    Selected(phase=Playing | Paused, ..) as run => {
      run.phase = if playing { Playing } else { Paused }
      None
    }
    Selected(selection~, phase=Ready | Ended) as run => {
      if playing {
        selection.playback.restart()
        self.reset_mix(selection.score)
        run.phase = Playing
      }
      None
    }
  }
}

///|
/// Resume Paused, or play Ready and Ended from the beginning.
pub fn Player::play(self : Player) -> Unit raise PlayError {
  if self.transport(playing=true) is Some(error) {
    raise error
  }
}

///|
pub fn Player::pause(self : Player) -> Unit raise PlayError {
  if self.transport(playing=false) is Some(error) {
    raise error
  }
}

///|
/// Render up to one block. A smaller positive limit advances by just that
/// many frames. A nonpositive limit returns an empty view and leaves the
/// clock untouched. Empty, Ready and Paused
/// render silence without advancing. A Playing
/// finite song becomes Ended at its end; Ended keeps rendering its tails. A
/// transport range failure silences the block, kills every voice and
/// leaves the player in Fault. `None` is the rendered block.
pub fn Player::process(
  self : Player,
  up_to~ : Int32 = self.block_size(),
) -> FaultReason? {
  let size = up_to.min(self.block_size()).max(0)
  self.output_frames = size
  self.last_sanitized_count = 0
  match self.session {
    Empty | Selected(phase=Ready | Paused, ..) => {
      self.bus.output.fill(0.0)
      return None
    }
    Fault(reason) => {
      self.bus.output.fill(0.0)
      return Some(reason)
    }
    Selected(phase=Playing | Ended, ..) => ()
  }
  guard size > 0 else { return None }
  // A manual read breaks the sequence of musical cuts. A completed
  // recording installs its new endpoint after its last block.
  self.cut_ticks = 0L
  match
    self.scheduler.process(
      output=self.bus.output.mut_view(end=size),
      reverb_send=self.bus.reverb_send.mut_view(end=size),
      delay_send=self.bus.delay_send.mut_view(end=size),
    ) {
    Completed => ()
    Exhausted => {
      self.session = Fault(TransportExhausted)
      return Some(TransportExhausted)
    }
  }
  self.last_sanitized_count = self.scheduler.last_sanitized_count() +
    self.bus.finish(self.gain, frames=size)
  if self.session is (Selected(selection~, phase=Playing) as run) &&
    selection.playback.capture_end(self.end) {
    run.phase = Ended
  }
  None
}

///|
/// Whether an effect of the text still sounds, or something of the past is on its way in
/// it, whatever the voices do.
pub fn Player::effects_sound(self : Player) -> Bool {
  self.scheduler.effects_sound()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call anywhere in the output it hands out: by itself and by
/// what it rendered. Returns 0 if output was clean.
pub fn Player::last_sanitized_count(self : Player) -> Int32 {
  self.last_sanitized_count
}

///|
/// Read-only view of the most recently processed stereo block.
pub fn Player::output(self : Player) -> @moondsp.StereoView {
  let block = self.bus.output_view
  if self.output_frames == block.length() {
    block
  } else {
    block.view(end=self.output_frames)
  }
}

///|
/// Change the tempo at the next unrendered sample, keeping the musical
/// position. A change the accepted song cannot take changes nothing.
pub fn Player::set_tempo(
  self : Player,
  tempo : @meter.Tempo,
) -> Unit raise FitError {
  match self.session {
    Empty | Fault(_) => {
      self.scheduler.set_tempo(tempo)
      self.bus.delay.set_bpm(@moondsp.Bpm::assume_valid(tempo.bpm()))
    }
    Selected(selection~, phase~) as run => {
      let playback = selection.playback.with_tempo(tempo)
      run.selection = { ..selection, playback, }
      if phase is (Playing | Paused) {
        self.scheduler.set_tempo(tempo)
        self.bus.delay.set_bpm(@moondsp.Bpm::assume_valid(tempo.bpm()))
      }
    }
  }
}

///|
/// The output gain. All that is mixed is multiplied by it, before the score's `master`.
pub fn Player::gain(self : Player) -> Double {
  self.gain.to_double()
}

///|
/// Set the output gain to `gain` and return true when it lies in 0..1;
/// otherwise keep the gain and return false.
pub fn Player::set_gain(self : Player, gain : Double) -> Bool {
  guard gain >= 0.0 && gain <= 1.0 else { return false }
  self.gain = Float::from_double(gain)
  true
}

///|
pub fn Player::state(self : Player) -> PlayState {
  match self.session {
    Empty => PlayState::Empty
    Selected(phase=Ready, ..) => Ready
    Selected(phase=Playing, ..) => Playing
    Selected(phase=Paused, ..) => Paused
    Selected(phase=Ended, ..) => Ended
    Fault(_) => Fault
  }
}

///|
/// Kind of the accepted score; `None` when there is none.
pub fn Player::score_kind(self : Player) -> ScoreKind? {
  self.score().map(score => score.kind())
}

///|
/// The accepted score's tempo, or the scheduler's when there is none.
pub fn Player::tempo(self : Player) -> @meter.Tempo {
  match self.session {
    Selected(selection~, ..) => selection.playback.tempo()
    Empty | Fault(_) => self.scheduler.tempo()
  }
}

///|
pub fn Player::bpm(self : Player) -> Double {
  self.tempo().bpm()
}

///|
/// The zero-based musical cycle position from the scheduler clock.
///
/// Ready and Empty are anchored at zero. Paused reads the frozen clock, and
/// Ended reports the accepted finite song's exact musical endpoint rather than
/// deriving it from a BPM/sample approximation.
pub fn Player::cycle_position(self : Player) -> Double {
  match self.session {
    Empty | Selected(phase=Ready, ..) | Fault(_) => 0.0
    Selected(phase=Playing | Paused, ..) => self.scheduler.cycle_position()
    Selected(phase=Ended, ..) => self.end.cycle()
  }
}

///|
/// The rendered sample position. Empty and Ready are at zero; Ended keeps the
/// song's end.
pub fn Player::sample_position(self : Player) -> Double {
  match self.session {
    Selected(phase=Ended, ..) => self.end.sample().to_double()
    Empty | Selected(phase=Ready, ..) => 0.0
    _ => self.scheduler.sample_counter().to_double()
  }
}

///|
/// Notes refused by the voices since this performance began. Finishing
/// the song keeps the count. Starting a new performance resets it.
pub fn Player::rejected_notes(self : Player) -> Int32 {
  self.scheduler.rejected_note_count()
}

///|
/// Report each tracked onset the player dispatches to `observer`: the sample
/// it sounds at and its event, with its source origin, frame, local start and
/// sound. `None`, the default, reports nothing. The observer runs on the
/// render path and must not allocate. `Cue::replace` also calls it, for notes that are due
/// at the next sample and still belong to the old sounds.
pub fn Player::observe_onsets(
  self : Player,
  observer : ((Int64, Onset) -> Unit)?,
) -> Unit {
  self.scheduler.observe_dispatch(observer)
}

///|
/// Report to `observer` what each sounding voice adds to the mix as `process`
/// renders it: where the slice starts in `output()`, the onset that started
/// the voice, and its audio. A voice may give several slices per block. The
/// audio includes the voice's gain, pan and ducking, but not its instrument's
/// shared body, the room, the delay, the output gain or the master. Scores
/// with no source identities are reported too. `None`, the default, reports
/// nothing. The onset and the slice are borrowed for the call. The observer
/// runs on the render path and must not allocate.
pub fn Player::observe_voices(
  self : Player,
  observer : ((Int32, Onset, @moondsp.VoiceSlice) -> Unit)?,
) -> Unit {
  self.scheduler.observe_voices(observer)
}

///|
/// Report to `observer`, at each block start, what every sounding voice reads
/// from each authored signal it follows, passing five unboxed arguments
/// `(sample, epoch, serial, material, value)`: the block's first sample, the
/// source epoch and signal atom serial (matching `Onset::epoch` / `Onset::atom`
/// so observation does not allocate a boxed `SourceAtomId`), the time in cycles
/// of the material that dispatched the voice's note, and the value. `None`, the
/// default, reports nothing and forgets the voices followed. The observer runs
/// on the render path and must not allocate.
pub fn Player::observe_signals(
  self : Player,
  observer : ((Int64, Int64, Int64, Double, Double) -> Unit)?,
) -> Unit {
  self.scheduler.observe_signals(observer)
}

///|
/// Why looking up a live instrument control handle on a `Player` failed.
#non_exhaustive
#derive(Eq, Debug)
pub suberror ControlLookupError {
  /// No instrument with this name is registered in this player's sound bank.
  UnknownInstrument(String)
  /// The instrument has no declared control with this name.
  UnknownControl(String, String)
  /// The control exists on the instrument, but is not a live shared-body control.
  NotLiveControl(String, String)
}

///|
pub impl Show for ControlLookupError with fn output(self, logger) {
  match self {
    UnknownInstrument(name) =>
      logger.write_string(
        "no instrument named '\{name}' is registered in this player",
      )
    UnknownControl(instrument, name) =>
      logger.write_string(
        "instrument '\{instrument}' has no control named '\{name}'",
      )
    NotLiveControl(instrument, name) =>
      logger.write_string(
        "control '\{name}' on instrument '\{instrument}' is not a live shared-body control",
      )
  }
}

///|
/// Opaque handle to one live shared-body control on a specific `Player`.
/// Resolved once off the audio thread; writes through `Player::set_control`
/// and `Player::apply_controls` perform zero string lookups and zero allocations.
struct InstrumentControlHandle {
  owner : Player
  pool : @moondsp.VoicePool[@moondsp.Control]
  spec : @palette.ControlSpec
  param : @moondsp.ParamHandle[@moondsp.Control]
}

///|
pub fn InstrumentControlHandle::spec(
  self : InstrumentControlHandle,
) -> @palette.ControlSpec {
  self.spec
}

///|
pub fn InstrumentControlHandle::name(self : InstrumentControlHandle) -> String {
  self.spec.name
}

///|
/// Pre-allocated batch of live instrument control writes applied atomically by
/// `Player::apply_controls`. Construct and reuse off the audio thread.
struct InstrumentControlBatch {
  handles : Array[InstrumentControlHandle]
  values : Array[Double]
  capacity : Int32
  mut overflowed : Bool
}

///|
pub fn InstrumentControlBatch::InstrumentControlBatch(
  capacity~ : Int32,
) -> InstrumentControlBatch {
  let cap = if capacity < 0 { 0 } else { capacity }
  {
    handles: Array(capacity=cap),
    values: Array(capacity=cap),
    capacity: cap,
    overflowed: false,
  }
}

///|
pub fn InstrumentControlBatch::clear(self : InstrumentControlBatch) -> Unit {
  self.handles.clear()
  self.values.clear()
  self.overflowed = false
}

///|
/// Stage a control update in this batch. Re-assigning a handle that is already
/// present updates its value in place without consuming another capacity slot.
#alias("_[_]=_")
pub fn InstrumentControlBatch::set(
  self : InstrumentControlBatch,
  handle : InstrumentControlHandle,
  value : Double,
) -> Unit {
  for i in 0..<self.handles.length() {
    let existing = self.handles[i]
    if physical_equal(existing.owner, handle.owner) &&
      physical_equal(existing.pool, handle.pool) &&
      existing.spec.key == handle.spec.key {
      self.values[i] = value
      return
    }
  }
  if self.handles.length() >= self.capacity {
    self.overflowed = true
    return
  }
  self.handles.push(handle)
  self.values.push(value)
}

///|
pub fn InstrumentControlBatch::length(self : InstrumentControlBatch) -> Int32 {
  self.handles.length()
}

///|
pub fn InstrumentControlBatch::capacity(self : InstrumentControlBatch) -> Int32 {
  self.capacity
}

///|
pub fn InstrumentControlBatch::is_overflowed(
  self : InstrumentControlBatch,
) -> Bool {
  self.overflowed
}

///|
/// Resolve a live shared-body control handle by instrument name and control
/// name (e.g. `player.control(instrument="plate", name="damping")`). Call off
/// the audio thread and reuse the returned handle for zero-allocation live
/// updates.
pub fn Player::control(
  self : Player,
  instrument~ : StringView,
  name~ : StringView,
) -> InstrumentControlHandle raise ControlLookupError {
  // Not that of the scores, where a sample can have the name of an instrument.
  let catalog = self.sounds.catalog()
  guard catalog.find(instrument) is Some(sound) &&
    catalog.instrument(sound) is Some(candidate) else {
    raise UnknownInstrument(instrument.to_owned())
  }
  let inst_name = sound.name()
  guard candidate.control(name) is Some(spec) else {
    raise UnknownControl(inst_name, name.to_owned())
  }
  guard spec.ownership is SharedLive else {
    raise NotLiveControl(inst_name, name.to_owned())
  }
  let pool = self.scheduler.voices(sound.pool())
  guard pool.body_control(spec.key.in_bank(sound.code())) is Some(param) else {
    raise NotLiveControl(inst_name, name.to_owned())
  }
  { owner: self, pool, spec, param, }
}

///|
/// Write one live shared-body control value on the audio thread. Allocates
/// nothing and rejects handles from other players or out-of-range values
/// without modifying DSP state.
pub fn Player::set_control(
  self : Player,
  handle : InstrumentControlHandle,
  value : Double,
) -> @moondsp.ControlStatus {
  guard physical_equal(self, handle.owner) else { return UnknownHandle }
  guard handle.spec.admits(value) else { return InvalidParamValue }
  handle.pool.set_body(handle.param, value)
}

///|
/// Apply a batch of live shared-body control writes atomically: either every
/// entry passes ownership, range, and DSP-target validation and takes effect,
/// or none of them are applied. Allocates nothing.
pub fn Player::apply_controls(
  self : Player,
  batch : InstrumentControlBatch,
) -> @moondsp.ControlStatus {
  if batch.overflowed {
    return CapacityExceeded
  }
  let count = batch.handles.length()
  for i in 0..<count {
    let handle = batch.handles[i]
    let value = batch.values[i]
    guard physical_equal(self, handle.owner) else { return UnknownHandle }
    guard handle.spec.admits(value) else { return InvalidParamValue }
    let status = handle.pool.check_body(handle.param, value)
    if !(status is Applied) {
      return status
    }
  }
  for i in 0..<count {
    let handle = batch.handles[i]
    ignore(handle.pool.set_body(handle.param, batch.values[i]))
  }
  Applied
}
