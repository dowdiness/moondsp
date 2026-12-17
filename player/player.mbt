///|
/// The player of one performance: it accepts scores, plays, pauses and ends
/// them, and renders blocks of stereo audio. It knows no platform; the
/// browser's AudioWorklet and an offline renderer drive it the same way.
pub struct Player {
  priv catalog : &@sound.CatalogReader
  priv scheduler : @scheduler.PatternScheduler
  priv mark_samples : () -> Unit
  priv context : @moondsp.DspContext
  priv bus : @master.Bus
  priv mut gain : Float
  priv mut session : Session
  priv end : @scheduler.EndPosition
  priv mut last_sanitized_count : Int32
  priv mut output_frames : Int32
  priv mut cut_ticks : Int64
}

///|
/// A player whose drums, instruments and samples sound as `sounds` says,
/// rendering in `ctx`'s format and reading samples from its store. Raises
/// which sound makes no voice pool, or that the scheduler cannot run that
/// format.
pub fn Player::Player(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
  catalog~ : &@sound.CatalogReader = @sound.Catalog::standard(),
) -> Player raise SetupError {
  let (scheduler, sampler_pool) = scheduler_with_sounds(ctx, sounds)
  {
    catalog,
    scheduler,
    mark_samples: () => sampler_pool.mark_samples(),
    context: ctx,
    bus: @master.Bus(ctx, @moondsp.Bpm::assume_valid(@mini.DEFAULT_BPM)),
    gain: @master.DEFAULT_GAIN,
    session: Empty,
    end: @scheduler.EndPosition(),
    last_sanitized_count: 0,
    output_frames: ctx.block_size(),
    cut_ticks: 0L,
  }
}

///|
pub fn Player::catalog(self : Player) -> @sound.Catalog {
  self.catalog.snapshot()
}

///|
pub fn Player::block_size(self : Player) -> Int32 {
  self.context.block_size()
}

///|
/// The output rate of the playback clock.
pub fn Player::sample_rate(self : Player) -> @transport.SampleRate {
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
  guard @transport.reachable(position) is Some(position) else { return None }
  Some(clock.sample_at(position))
}

///|
/// Reclaim replaced waveforms no sounding sampler voice reads. Call before
/// loading a waveform into this player's context store (ADR-0026). Allocates
/// nothing; the pool stays private to the player.
pub fn Player::reclaim_samples(self : Player) -> Unit {
  let store = self.context.samples()
  store.scan(self.mark_samples)
}

///|
priv enum Session {
  Empty
  Selected(choice~ : Choice, mut phase~ : Phase)
  Fault(FaultReason)
}

///|
priv enum Choice {
  Local(mut score~ : Score, mut playback~ : @scheduler.ExecutableScore)
  Shared(@scheduler.Stream)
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
pub extend ScoreKind with Eq::{not_equal, equal}

///|
pub extend ScoreKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Why a player went into Fault.
#derive(Eq, Debug)
pub enum FaultReason {
  /// The transport's range ran out while rendering.
  TransportExhausted
}

///|
pub extend FaultReason with Eq::{not_equal, equal}

///|
pub extend FaultReason with @moonbitlang/core/debug.Debug::{to_repr}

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
pub extend PlayState with Eq::{not_equal, equal}

///|
pub extend PlayState with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Why `Player(ctx, sounds)` refuses.
#derive(Eq, Debug)
pub suberror SetupError {
  /// The scheduler cannot run the context's sample rate and block size.
  UnsupportedFormat
  /// A drum's patch makes no voice pool for this context.
  InvalidDrum(@sound.Drum, @moondsp.VoicePoolError)
  /// An instrument's patch makes no voice pool for this context.
  InvalidInstrument(@sound.Instrument, @moondsp.VoicePoolError)
  /// The sampler's patch makes no voice pool for this context.
  InvalidSampler(@moondsp.VoicePoolError)
}

///|
pub fn SetupError::message(self : SetupError) -> String {
  match self {
    UnsupportedFormat => "the player cannot run this sample rate and block size"
    InvalidDrum(drum, error) =>
      "the \{drum.name()} drum makes no voice pool: \{error}"
    InvalidInstrument(instrument, error) =>
      "the \{instrument.name()} instrument makes no voice pool: \{error}"
    InvalidSampler(error) => "the sampler makes no voice pool: \{error}"
  }
}

///|
pub using @scheduler {type FitError, type Onset}

///|
#derive(Eq, Debug)
pub suberror AdmissionError {
  Unfit(FitError)
  IncompatibleCatalog
}

///|
pub fn AdmissionError::message(self : AdmissionError) -> String {
  match self {
    Unfit(error) => error.message()
    IncompatibleCatalog =>
      "score was compiled for a different sample catalog; compile it for this player"
  }
}

///|
#derive(Eq, Debug)
pub suberror ReplaceError {
  RestartRequired
  EvaluationLimit
  Faulted(FaultReason)
}

///|
pub fn ReplaceError::message(self : ReplaceError) -> String {
  match self {
    RestartRequired => "song layout changed; restart required"
    EvaluationLimit =>
      "live voices and new score exceed the control evaluation budget"
    Faulted(reason) => reason.message()
  }
}

///|
#derive(Eq, Debug)
pub suberror PlayError {
  NoSong
  Faulted(FaultReason)
}

///|
pub fn PlayError::message(self : PlayError) -> String {
  match self {
    NoSong => "no Current song; update source before Play"
    Faulted(reason) => reason.message()
  }
}

///|
pub fn FaultReason::message(self : FaultReason) -> String {
  match self {
    TransportExhausted => "transport range exhausted"
  }
}

///|
fn Player::score(self : Player) -> Score? {
  match self.session {
    Selected(choice=Local(score~, ..), ..) => Some(score)
    _ => None
  }
}

///|
pub fn Player::query_window(self : Player) -> @pattern.QueryWindow {
  self.scheduler.max_query_window()
}

///|
pub struct Cue {
  /// The player this cue controls, including after another cue takes over.
  player : Player
  priv score : Score
  priv playback : @scheduler.ExecutableScore
}

///|
pub fn Cue::score(self : Cue) -> Score {
  self.score
}

///|
#derive(Eq, Debug)
pub suberror StartError {
  StartFaulted(FaultReason)
}

///|
pub fn StartError::message(self : StartError) -> String {
  let StartFaulted(reason) = self
  reason.message()
}

///|
fn Cue::check_start(self : Cue) -> Unit raise StartError {
  if self.player.session is Fault(reason) {
    raise StartFaulted(reason)
  }
}

///|
/// Restart this cue on its player at sample zero and its authored tempo.
pub fn Cue::start(self : Cue) -> Unit raise StartError {
  self.check_start()
  self.player.begin(self.score, self.playback)
}

///|
/// Start a fresh performance, eliding only complete blocks before the first
/// song part (never an existing voice or tail). Returns the absolute sample
/// of the first block the caller will process.
pub fn Cue::start_skipping_leading_silence(
  self : Cue,
  max_skip_frames~ : UInt32,
) -> Int64 raise StartError {
  self.check_start()
  let skipped = @scheduler.start_skipping_leading_silence(
    self.playback,
    max_skip_frames~,
  ) catch {
    _ => raise StartFaulted(TransportExhausted)
  }
  self.player.enter_playing(self.score, self.playback)
  skipped
}

///|
fn Player::begin(
  self : Player,
  score : Score,
  playback : @scheduler.ExecutableScore,
) -> Unit {
  @scheduler.start(playback)
  self.enter_playing(score, playback)
}

///|
/// Both the player and the recorder apply the authored mix at the
/// effective tempo of this performance.
#internal(offline_rendering)
pub fn apply_mix(
  bus : @master.Bus,
  score : @mini.ScoreInfo,
  tempo : @transport.Tempo,
) -> Unit {
  let config = score.delay()
  let delay_config = @moondsp.StereoDelayConfig(
    left_beats=config.left_beats(),
    right_beats=config.right_beats(),
    feedback=config.feedback(),
    damping=config.damping(),
  ) catch {
    _ =>
      abort("mini DelayConfig invariant guarantees a valid StereoDelayConfig")
  }
  bus.delay.configure(delay_config, bpm=@moondsp.Bpm::assume_valid(tempo.bpm()))
  let config = score.master()
  let dynamics_config = @moondsp.MasterDynamicsConfig::glue(
    drive=config.drive(),
    compression=config.compression(),
  ) catch {
    _ =>
      abort(
        "mini MasterConfig invariant guarantees a valid MasterDynamicsConfig",
      )
  }
  bus.dynamics.configure(dynamics_config)
}

///|
fn Player::select(
  self : Player,
  score : Score,
  playback : @scheduler.ExecutableScore,
  phase : Phase,
) -> Unit {
  match self.session {
    Empty => self.session = Selected(choice=Local(score~, playback~), phase~)
    Selected(choice=Local(..) as current, ..) as selected => {
      current.score = score
      current.playback = playback
      selected.phase = phase
    }
    Selected(choice=Shared(_), ..) =>
      abort("a shared player cannot accept local cues")
    Fault(_) => abort("faulted player cannot select a score")
  }
}

///|
fn Player::enter_playing(
  self : Player,
  score : Score,
  playback : @scheduler.ExecutableScore,
) -> Unit {
  self.cut_ticks = 0L
  self.bus.reset()
  apply_mix(self.bus, score.info, self.scheduler.tempo())
  self.select(score, playback, Playing)
}

///|
/// Make this cue the player's score without starting or rewinding the
/// performance. Playing and Paused continue with it; a song arranged
/// differently (another set of occurrences, starts, lengths or repetition, or
/// a switch between pattern and song) raises `RestartRequired`. Empty and
/// Ready become Ready; Ended keeps its position, and the next `play` starts
/// this cue.
pub fn Cue::replace(self : Cue) -> Unit raise ReplaceError {
  let player = self.player
  let score = self.score
  let phase = match player.session {
    Empty => Phase::Ready
    Selected(phase~, ..) => phase
    Fault(reason) => raise Faulted(reason)
  }
  if phase.continues_on_replace() {
    @local.replace(self.playback) catch {
      ArrangementChanged => raise RestartRequired
      EvaluationLimit => raise ReplaceError::EvaluationLimit
    }
    apply_mix(player.bus, score.info, player.scheduler.tempo())
  }
  player.select(score, self.playback, phase)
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
pub fn Player::transport(self : Player, playing~ : Bool) -> PlayError? {
  match self.session {
    Empty => return Some(NoSong)
    Fault(reason) => return Some(Faulted(reason))
    Selected(..) as run if !playing =>
      if run.phase is Playing {
        run.phase = Paused
      }
    Selected(phase=Playing | Paused, ..) as run => run.phase = Playing
    Selected(choice=Local(score~, playback~), phase=Ready | Ended) =>
      self.begin(score, playback)
    Selected(choice=Shared(stream), phase=Ready | Ended) as run => {
      self.install(stream, restart=true)
      run.phase = Playing
    }
  }
  None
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
  if self.session is (Selected(phase=Playing, ..) as run) {
    let ended = match run.choice {
      Local(playback~, ..) => playback.capture_end(self.end)
      Shared(stream) => stream.capture_end(self.end)
    }
    if ended {
      run.phase = Ended
    }
  }
  None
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
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  match self.session {
    Empty | Fault(_) => {
      self.scheduler.set_tempo(tempo)
      self.bus.delay.set_bpm(@moondsp.Bpm::assume_valid(tempo.bpm()))
    }
    Selected(choice~, phase~) => {
      let active = phase is (Playing | Paused)
      match choice {
        Local(..) as current => {
          let next = current.playback.with_tempo(tempo)
          if active {
            self.scheduler.set_tempo(tempo)
          }
          current.playback = next
        }
        Shared(stream) => {
          guard stream.change_tempo(tempo, active) else {
            raise @scheduler.FitError::RepeatShorterThanBlock
          }
        }
      }
      if active {
        self.bus.delay.set_bpm(@moondsp.Bpm::assume_valid(tempo.bpm()))
      }
    }
  }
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
pub fn Player::mode(self : Player) -> ScoreKind? {
  if self.session is Selected(choice=Shared(stream), ..) {
    return if stream.song() { Some(Song) } else { Some(Pattern) }
  }
  self.score().map(score => score.kind())
}

///|
/// The accepted score's tempo, or the scheduler's when there is none.
pub fn Player::tempo(self : Player) -> @transport.Tempo {
  match self.session {
    Selected(choice=Local(playback~, ..), ..) => playback.tempo()
    Selected(choice=Shared(stream), ..) => stream.tempo()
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
/// render path and must not allocate.
pub fn Player::observe_onsets(
  self : Player,
  observer : ((Int64, Onset) -> Unit)?,
) -> Unit {
  self.scheduler.observe_dispatch(observer)
}

///|
/// Report to `observer`, at each block start, what every sounding voice reads
/// from each authored signal it follows: the block's first sample, the
/// signal's source atom, the time in cycles of the material that dispatched
/// the voice's note, and the value. `None`, the default, reports nothing and
/// forgets the voices followed. The observer runs on the render path and must
/// not allocate.
pub fn Player::observe_signals(
  self : Player,
  observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?,
) -> Unit {
  self.scheduler.observe_signals(observer)
}
