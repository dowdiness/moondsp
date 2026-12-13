///|
/// The player of one performance: it accepts scores, plays, pauses and ends
/// them, and renders blocks of stereo audio. It knows no platform; the
/// browser's AudioWorklet and an offline renderer drive it the same way.
pub struct Player {
  priv catalog : &@sound.CatalogReader
  priv scheduler : @scheduler.PatternScheduler
  priv mark_samples : () -> Unit
  priv context : @moondsp.DspContext
  priv reverb : @moondsp.StereoReverb
  priv delay : @moondsp.StereoDelay
  priv dynamics : @moondsp.MasterDynamics
  priv reverb_send : @moondsp.StereoBuffer
  priv reverb_wet : @moondsp.StereoBuffer
  priv delay_send : @moondsp.StereoBuffer
  priv delay_wet : @moondsp.StereoBuffer
  priv output : @moondsp.StereoBuffer
  priv output_view : @moondsp.StereoView
  priv mut gain : Float
  priv mut session : Session
  priv mut last_sanitized_count : Int32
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
  let size = ctx.block_size()
  let output = @moondsp.StereoBuffer::filled(size)
  let output_view = output.view(end=size)
  {
    catalog,
    scheduler,
    mark_samples: () => sampler_pool.mark_samples(),
    context: ctx,
    reverb: @moondsp.StereoReverb::StereoReverb(ctx.sample_rate()) catch {
      _ => abort("the default reverb, decay 2.4 s and damping 0.35, is valid")
    },
    delay: @moondsp.StereoDelay::StereoDelay(
      ctx.sample_rate(),
      bpm=@moondsp.Bpm::assume_valid(@mini.DEFAULT_BPM),
    ) catch {
      _ => abort("the default stereo delay is valid")
    },
    dynamics: @moondsp.MasterDynamics(ctx.sample_rate()),
    reverb_send: @moondsp.StereoBuffer::filled(size),
    reverb_wet: @moondsp.StereoBuffer::filled(size),
    delay_send: @moondsp.StereoBuffer::filled(size),
    delay_wet: @moondsp.StereoBuffer::filled(size),
    output,
    output_view,
    gain: 0.5,
    session: Empty,
    last_sanitized_count: 0,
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
  Ready(AcceptedScore)
  Playing(AcceptedScore)
  Paused(AcceptedScore)
  Ended(AcceptedScore, Int64, Double)
  Fault(FaultReason)
}

///|
priv struct AcceptedScore {
  score : Score
  playback : @scheduler.Playback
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
pub using @scheduler {type FitError}

///|
#derive(Eq, Debug)
pub suberror AdmissionError {
  Unfit(FitError)
  /// The score has more materials than a player plays.
  TooManyMaterials
  /// The score was compiled for a player with shorter blocks.
  CompiledForShorterBlocks
  IncompatibleCatalog
}

///|
pub fn AdmissionError::message(self : AdmissionError) -> String {
  match self {
    Unfit(error) => error.message()
    TooManyMaterials => "playback source exceeds 256 material entries"
    IncompatibleCatalog =>
      "score was compiled for a different sample catalog; compile it for this player"
    CompiledForShorterBlocks =>
      "score was compiled for a player with shorter blocks; compile it for this player"
  }
}

///|
#derive(Eq, Debug)
pub suberror ReplaceError {
  RestartRequired
  TooManyRetainedMaterials
  Faulted(FaultReason)
}

///|
pub fn ReplaceError::message(self : ReplaceError) -> String {
  match self {
    RestartRequired => "song layout changed; restart required"
    TooManyRetainedMaterials =>
      "playback would retain more than 256 material entries; wait for their boundaries or Restart"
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
fn Session::score(self : Session) -> Score? {
  match self {
    Empty | Fault(_) => None
    Ready(score) | Playing(score) | Paused(score) | Ended(score, _, _) =>
      Some(score.score)
  }
}

///|
pub fn Player::query_window(self : Player) -> @pattern.QueryWindow {
  self.scheduler.max_query_window()
}

///|
pub struct Cue {
  priv player : Player
  priv accepted : AcceptedScore
}

///|
pub fn Cue::score(self : Cue) -> Score {
  self.accepted.score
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
pub struct Performance {
  priv player : Player
}

///|
pub fn Cue::start(self : Cue) -> Performance raise StartError {
  if self.player.session is Fault(reason) {
    raise StartFaulted(reason)
  }
  self.player.begin(self.accepted)
  { player: self.player, }
}

///|
/// Start a fresh performance, eliding only complete blocks before the first
/// song part (never an existing voice or tail). Returns the absolute sample
/// of the first block the caller will process.
pub fn Cue::start_skipping_leading_silence(
  self : Cue,
  max_skip_frames~ : UInt32,
) -> (Performance, Int64) raise StartError {
  if self.player.session is Fault(reason) {
    raise StartFaulted(reason)
  }
  let skipped = self.accepted.playback.start_skipping_leading_silence(
    max_skip_frames~,
  ) catch {
    _ => raise StartFaulted(TransportExhausted)
  }
  self.player.enter_playing(self.accepted)
  ({ player: self.player, }, skipped)
}

///|
pub fn Performance::block_size(self : Performance) -> Int32 {
  self.player.block_size()
}

///|
pub fn Performance::process(self : Performance) -> FaultReason? {
  self.player.process()
}

///|
/// Read-only view of the most recently processed stereo block.
pub fn Performance::output(self : Performance) -> @moondsp.StereoView {
  self.player.output()
}

///|
fn Player::begin(self : Player, accepted : AcceptedScore) -> Unit {
  accepted.playback.start()
  self.enter_playing(accepted)
}

///|
fn Player::apply_delay_config(
  self : Player,
  config : @mini.DelayConfig,
) -> Unit {
  let delay_config = @moondsp.StereoDelayConfig(
    left_beats=config.left_beats(),
    right_beats=config.right_beats(),
    feedback=config.feedback(),
    damping=config.damping(),
  ) catch {
    _ =>
      abort("mini DelayConfig invariant guarantees a valid StereoDelayConfig")
  }
  self.delay.configure(delay_config)
}

///|
fn Player::apply_delay_bpm(self : Player, bpm : Double) -> Unit {
  self.delay.set_bpm(@moondsp.Bpm::assume_valid(bpm))
}

///|
fn Player::apply_master_config(
  self : Player,
  config : @mini.MasterConfig,
) -> Unit {
  let dynamics_config = @moondsp.MasterDynamicsConfig::glue(
    drive=config.drive(),
    compression=config.compression(),
  ) catch {
    _ =>
      abort(
        "mini MasterConfig invariant guarantees a valid MasterDynamicsConfig",
      )
  }
  self.dynamics.configure(dynamics_config)
}

///|
fn Player::enter_playing(self : Player, accepted : AcceptedScore) -> Unit {
  self.reverb.reset()
  self.delay.reset()
  self.dynamics.reset()
  self.apply_delay_config(accepted.score.delay())
  self.apply_delay_bpm(accepted.playback.bpm())
  self.apply_master_config(accepted.score.master())
  self.session = Playing(accepted)
}

///|
/// A compiled score must have been admitted for a window at least as long as
/// this player's, so a score compiled by a player with shorter blocks cannot
/// overrun this one.
pub fn Player::cue(self : Player, score : Score) -> Cue raise AdmissionError {
  { player: self, accepted: self.admit(score), }
}

///|
fn Player::admit(
  self : Player,
  score : Score,
) -> AcceptedScore raise AdmissionError {
  match score.work {
    Admitted(window, catalog) => {
      guard self.catalog().extends_layout(catalog) else {
        raise IncompatibleCatalog
      }
      if window.span() < self.scheduler.max_query_window().span() {
        raise CompiledForShorterBlocks
      }
    }
    CallerAnswers => ()
  }
  let playback = @scheduler.Playback(
    self.scheduler,
    score.snapshot,
    score.tempo,
    material_limit=PLAYBACK_MATERIAL_LIMIT,
  ) catch {
    Unfit(error) => raise AdmissionError::Unfit(error)
    MaterialLimit => raise TooManyMaterials
  }
  { score, playback, }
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
  let accepted = self.accepted
  player.session = match player.session {
    Playing(_) | Paused(_) as session => {
      accepted.playback.replace() catch {
        ArrangementChanged => raise RestartRequired
        MaterialLimit => raise TooManyRetainedMaterials
      }
      player.apply_delay_config(accepted.score.delay())
      player.apply_delay_bpm(accepted.playback.bpm())
      player.apply_master_config(accepted.score.master())
      if session is Paused(_) {
        Paused(accepted)
      } else {
        Playing(accepted)
      }
    }
    Ended(_, position, cycle) => Ended(accepted, position, cycle)
    Empty | Ready(_) => Ready(accepted)
    Fault(reason) => raise Faulted(reason)
  }
}

///|
/// Resume Paused, or play Ready and Ended from the beginning.
pub fn Player::play(self : Player) -> Unit raise PlayError {
  match self.session {
    Empty => raise NoSong
    Fault(reason) => raise Faulted(reason)
    Playing(_) => ()
    Paused(score) => self.session = Playing(score)
    Ready(score) | Ended(score, _, _) => {
      score.playback.start()
      self.reverb.reset()
      self.delay.reset()
      self.dynamics.reset()
      self.apply_delay_config(score.score.delay())
      self.apply_delay_bpm(score.playback.bpm())
      self.apply_master_config(score.score.master())
      self.session = Playing(score)
    }
  }
}

///|
pub fn Player::pause(self : Player) -> Unit raise PlayError {
  match self.session {
    Empty => raise NoSong
    Fault(reason) => raise Faulted(reason)
    Playing(score) => self.session = Paused(score)
    Ready(_) | Paused(_) | Ended(_, _, _) => ()
  }
}

///|
/// Render the next block into the player's output. Empty, Ready and Paused
/// render silence without advancing. A Playing
/// finite song becomes Ended at its end; Ended keeps rendering its tails. A
/// scheduler transport error silences the block, kills every voice and
/// leaves the player in Fault. `None` is the rendered block.
pub fn Player::process(self : Player) -> FaultReason? {
  let size = self.context.block_size()
  let left = self.output.left()
  let right = self.output.right()
  self.output.fill(0.0)
  self.last_sanitized_count = 0
  match self.session {
    Empty | Ready(_) | Paused(_) => return None
    Fault(reason) => return Some(reason)
    Playing(_) | Ended(_, _, _) => ()
  }
  if self.scheduler.process(
      output=self.output.mut_view(end=size),
      reverb_send=self.reverb_send.mut_view(end=size),
      delay_send=self.delay_send.mut_view(end=size),
    )
    is Exhausted {
    self.session = Fault(TransportExhausted)
    return Some(TransportExhausted)
  }
  self.reverb.process(
    input=self.reverb_send.view(end=size),
    output=self.reverb_wet.mut_view(end=size),
  )
  self.apply_delay_bpm(self.bpm())
  self.delay.process(
    input=self.delay_send.view(end=size),
    output=self.delay_wet.mut_view(end=size),
  )
  let gain = self.gain
  let reverb_left = self.reverb_wet.left()
  let reverb_right = self.reverb_wet.right()
  let delay_left = self.delay_wet.left()
  let delay_right = self.delay_wet.right()
  for i in 0..<size {
    left.set(i, (left.get(i) + reverb_left.get(i) + delay_left.get(i)) * gain)
    right.set(
      i,
      (right.get(i) + reverb_right.get(i) + delay_right.get(i)) * gain,
    )
  }
  let pre_sanitized = @moondsp.sanitize_buffer(left.mut_view(end=size)) +
    @moondsp.sanitize_buffer(right.mut_view(end=size))
  self.dynamics.process_in_place(self.output.mut_view(end=size))
  self.last_sanitized_count = self.scheduler.last_sanitized_count() +
    pre_sanitized +
    @moondsp.sanitize_buffer(left.mut_view(end=size)) +
    @moondsp.sanitize_buffer(right.mut_view(end=size))
  if self.session is Playing(score) {
    match self.scheduler.song_end() {
      Ahead => ()
      Reached(sample, position) =>
        self.session = Ended(score, sample, position.to_double())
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

///|
/// Read-only view of the most recently processed stereo block.
pub fn Player::output(self : Player) -> @moondsp.StereoView {
  self.output_view
}

///|
/// Change the tempo at the next unrendered sample, keeping the musical
/// position. A change the accepted song cannot take changes nothing.
pub fn Player::set_tempo(
  self : Player,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  self.session = match self.session {
    Empty | Fault(_) as session => {
      self.scheduler.set_tempo(tempo)
      session
    }
    Playing(score) => Playing(score.at_tempo(tempo))
    Paused(score) => Paused(score.at_tempo(tempo))
    Ready(score) => Ready(score.at_tempo(tempo))
    Ended(score, position, cycle) =>
      Ended(score.at_tempo(tempo), position, cycle)
  }
  self.apply_delay_bpm(self.bpm())
}

///|
fn AcceptedScore::at_tempo(
  self : AcceptedScore,
  tempo : @transport.Tempo,
) -> AcceptedScore raise FitError {
  let playback = self.playback.with_tempo(tempo)
  playback.retime()
  { ..self, playback, }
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
    Ready(_) => Ready
    Playing(_) => Playing
    Paused(_) => Paused
    Ended(_, _, _) => Ended
    Fault(_) => Fault
  }
}

///|
/// Kind of the accepted score; `None` when there is none.
pub fn Player::mode(self : Player) -> ScoreKind? {
  self.session.score().map(score => score.kind())
}

///|
/// The accepted score's tempo, or the scheduler's when there is none.
pub fn Player::bpm(self : Player) -> Double {
  match self.session {
    Ready(score) | Playing(score) | Paused(score) | Ended(score, _, _) =>
      score.playback.bpm()
    Empty | Fault(_) => self.scheduler.bpm()
  }
}

///|
/// The zero-based musical cycle position from the scheduler clock.
///
/// Ready and Empty are anchored at zero. Paused reads the frozen clock, and
/// Ended reports the accepted finite song's exact musical endpoint rather than
/// deriving it from a BPM/sample approximation.
pub fn Player::cycle_position(self : Player) -> Double {
  match self.session {
    Empty | Ready(_) | Fault(_) => 0.0
    Playing(_) | Paused(_) => self.scheduler.cycle_position()
    Ended(_, _, cycle) => cycle
  }
}

///|
/// The rendered sample position. Empty and Ready are at zero; Ended keeps the
/// song's end.
pub fn Player::sample_position(self : Player) -> Double {
  match self.session {
    Ended(_, position, _) => position.to_double()
    Empty | Ready(_) => 0.0
    _ => self.scheduler.sample_counter().to_double()
  }
}

///|
/// Accepted material changes still waiting for their entry boundary, while
/// Playing or Paused.
pub fn Player::pending_materials(self : Player) -> Int32 {
  match self.session {
    Playing(_) | Paused(_) => self.scheduler.pending_material_change_count()
    _ => 0
  }
}

///|
/// Accepted finite material changes that cannot enter during this Play.
pub fn Player::skipped_materials(self : Player) -> Int32 {
  match self.session {
    Playing(_) | Paused(_) => self.scheduler.skipped_material_change_count()
    _ => 0
  }
}

///|
/// Notes dropped during this Play because an onset value lies outside its
/// domain or the sound routes to a pool the scheduler does not play, while
/// Playing or Paused.
pub fn Player::rejected_notes(self : Player) -> Int32 {
  match self.session {
    Playing(_) | Paused(_) => self.scheduler.rejected_note_count()
    _ => 0
  }
}

///|
/// Report each tracked onset the player dispatches to `observer`: the sample
/// it sounds at and its event, with its source origin, frame, local start and
/// sound. `None`, the default, reports nothing. The observer runs on the
/// render path and must not allocate.
pub fn Player::observe_onsets(
  self : Player,
  observer : ((Int64, @pattern.EventWithOrigin[@score.ScoreEvent]) -> Unit)?,
) -> Unit {
  self.scheduler.observe_onsets(observer)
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
