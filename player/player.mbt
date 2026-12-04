///|
/// The player of one performance: it accepts scores, plays, pauses and ends
/// them, and renders blocks of stereo audio. It knows no platform; the
/// browser's AudioWorklet and an offline renderer drive it the same way.
pub struct Player {
  priv scheduler : @scheduler.PatternScheduler
  priv sampler_pool : @moondsp.VoicePool
  priv context : @moondsp.DspContext
  priv reverb : @moondsp.StereoReverb
  priv send_left : @moondsp.AudioBuffer
  priv send_right : @moondsp.AudioBuffer
  priv wet_left : @moondsp.AudioBuffer
  priv wet_right : @moondsp.AudioBuffer
  priv left : @moondsp.AudioBuffer
  priv right : @moondsp.AudioBuffer
  priv mut gain : Double
  priv mut session : Session
}

///|
/// A player whose drums, instruments and samples sound as `sounds` says,
/// rendering in `ctx`'s format and reading samples from its store. Raises
/// which sound makes no voice pool, or that the scheduler cannot run that
/// format.
pub fn Player::Player(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
) -> Player raise SetupError {
  let (scheduler, sampler_pool) = scheduler_with_sounds(ctx, sounds)
  let size = ctx.block_size()
  {
    scheduler,
    sampler_pool,
    context: ctx,
    reverb: @moondsp.StereoReverb::StereoReverb(ctx.sample_rate()),
    send_left: @moondsp.AudioBuffer::filled(size),
    send_right: @moondsp.AudioBuffer::filled(size),
    wet_left: @moondsp.AudioBuffer::filled(size),
    wet_right: @moondsp.AudioBuffer::filled(size),
    left: @moondsp.AudioBuffer::filled(size),
    right: @moondsp.AudioBuffer::filled(size),
    gain: 0.5,
    session: Empty,
  }
}

///|
pub fn Player::block_size(self : Player) -> Int32 {
  self.context.block_size()
}

///|
pub fn Player::sample_at(
  self : Player,
  score : Score,
  position : @pattern.Rational,
) -> Int64? {
  match
    score.tempo.sample_at_start(
      position,
      sample_rate=self.context.sample_rate().hz(),
    ) {
    Ok(sample) if sample >= 0L => Some(sample)
    _ => None
  }
}

///|
/// Reclaim replaced waveforms no sounding sampler voice reads. Call before
/// loading a waveform into this player's context store (ADR-0026). Allocates
/// nothing; the pool stays private to the player.
pub fn Player::reclaim_samples(self : Player) -> Unit {
  let store = self.context.samples()
  store.begin_scan()
  self.sampler_pool.mark_samples()
  store.end_scan()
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
  start : @scheduler.PlaybackStart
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
  /// The playing song's end lies past the transport's range.
  SongEndUnreachable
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
/// A tempo outside 0.001..1000 BPM.
#derive(Eq, Debug)
pub suberror TempoOutOfRange

///|
pub fn TempoOutOfRange::message(self : TempoOutOfRange) -> String {
  ignore(self)
  "tempo must be 0.001..1000 BPM"
}

///|
/// Why a score cannot be built.
#derive(Eq, Debug)
pub suberror ScoreError {
  /// Mini refused the input.
  InvalidSource(@mini.SourceProblem)
  /// The score's tempo is out of range.
  Tempo(TempoOutOfRange)
}

///|
/// The diagnostic the browser shows for `self`.
pub fn ScoreError::message(self : ScoreError) -> String {
  match self {
    InvalidSource(problem) => problem.to_string()
    Tempo(error) => error.message()
  }
}

///|
/// Why `Player(ctx, sounds)` refuses.
#derive(Eq, Debug)
pub suberror SetupError {
  /// The scheduler cannot run the context's sample rate and block size.
  UnsupportedFormat
  /// A drum's template makes no voice pool.
  InvalidDrum(@score.Drum, @moondsp.VoicePoolError)
  /// An instrument's template makes no voice pool.
  InvalidInstrument(@score.Instrument, @moondsp.VoicePoolError)
  /// The sampler's voice makes no voice pool.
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
  /// The player is in Fault and accepts nothing.
  Faulted(FaultReason)
}

///|
pub fn AdmissionError::message(self : AdmissionError) -> String {
  match self {
    Unfit(error) => error.message()
    TooManyMaterials => "playback source exceeds 256 material entries"
    CompiledForShorterBlocks =>
      "score was compiled for a player with shorter blocks; compile it for this player"
    Faulted(reason) => reason.message()
  }
}

///|
#derive(Eq, Debug)
pub suberror UpdateError {
  Admission(AdmissionError)
  RestartRequired
  TooManyRetainedMaterials
  TransportRange
}

///|
pub fn UpdateError::message(self : UpdateError) -> String {
  match self {
    Admission(error) => error.message()
    RestartRequired => "song layout changed; restart required"
    TooManyRetainedMaterials =>
      "playback would retain more than 256 material entries; wait for their boundaries or Restart"
    TransportRange => "tempo change exceeds transport range"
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
#derive(Eq, Debug)
pub suberror TempoError {
  Unfit(FitError)
  TransportRange
}

///|
pub fn TempoError::message(self : TempoError) -> String {
  match self {
    Unfit(error) => error.message()
    TransportRange => "tempo change exceeds transport range"
  }
}

///|
pub fn FaultReason::message(self : FaultReason) -> String {
  match self {
    SongEndUnreachable => "song end exceeds transport range"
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
/// Compile frozen Mini input into a score this player can accept: the input
/// must fit the work this player admits at every tempo it supports.
pub fn Player::compile(
  self : Player,
  input : @mini.PlaybackInput,
) -> Score raise ScoreError {
  // Admission covers every supported future tempo, including the demo control.
  let window = self.scheduler.max_query_window()
  let compiled = input.compile(query_window=window) catch {
    problem => raise InvalidSource(problem)
  }
  let snapshot = match compiled.material() {
    Pattern(snapshot) =>
      @scheduler.PlaybackSnapshot::pattern(snapshot.playback())
    Song(song, repeat) => @scheduler.PlaybackSnapshot::song(song, repeat~)
  }
  {
    tempo: score_tempo(compiled.bpm()).value,
    snapshot,
    work: Admitted(window),
  }
}

///|
/// A score's tempo from the BPM its source declares.
fn score_tempo(bpm : Double) -> Tempo raise ScoreError {
  Tempo(bpm) catch {
    error => raise Tempo(error)
  }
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
pub fn Performance::block_size(self : Performance) -> Int32 {
  self.player.block_size()
}

///|
pub fn Performance::process(self : Performance) -> FaultReason? {
  self.player.process()
}

///|
pub fn Performance::left_sample(self : Performance, index : Int32) -> Double {
  self.player.left_sample(index)
}

///|
pub fn Performance::right_sample(self : Performance, index : Int32) -> Double {
  self.player.right_sample(index)
}

///|
fn Player::begin(self : Player, accepted : AcceptedScore) -> Unit {
  accepted.start.start()
  self.reverb.reset()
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
    Admitted(window) =>
      if window.span() < self.scheduler.max_query_window().span() {
        raise CompiledForShorterBlocks
      }
    CallerAnswers => ()
  }
  match
    self.scheduler.prepare_start(
      score.snapshot,
      score.tempo,
      material_limit=PLAYBACK_MATERIAL_LIMIT,
    ) {
    Err(Unfit(error)) => raise Unfit(error)
    Err(MaterialLimit) => raise TooManyMaterials
    Ok(start) => { score, start, }
  }
}

///|
fn Player::continue_score(
  self : Player,
  score : Score,
) -> Unit raise UpdateError {
  match
    self.scheduler.accept_playback(
      score.snapshot,
      score.tempo,
      material_limit=PLAYBACK_MATERIAL_LIMIT,
    ) {
    Err(ArrangementChanged) => raise RestartRequired
    Err(Unfit(error)) => raise Admission(Unfit(error))
    Err(MaterialLimit) => raise TooManyRetainedMaterials
    Err(Transport(_)) => raise TransportRange
    Ok(_) => ()
  }
}

///|
/// Accept `score` without starting or rewinding the performance. Playing and
/// Paused continue with it; a song arranged differently (another set of
/// occurrences, starts, lengths or repetition, or a switch between pattern
/// and song) raises `RestartRequired`. Empty and Ready become Ready; Ended keeps its position,
/// and the next `play` starts `score`.
pub fn Player::update(self : Player, score : Score) -> Unit raise UpdateError {
  match self.session {
    Playing(_) | Paused(_) => {
      let accepted = self.admit(score) catch { error => raise Admission(error) }
      self.continue_score(score)
      self.session = match self.session {
        Paused(_) => Paused(accepted)
        _ => Playing(accepted)
      }
    }
    Ended(_, position, cycle) => {
      let accepted = self.admit(score) catch { error => raise Admission(error) }
      self.session = Ended(accepted, position, cycle)
    }
    Empty | Ready(_) => {
      let accepted = self.admit(score) catch { error => raise Admission(error) }
      self.session = Ready(accepted)
    }
    Fault(reason) => raise Admission(Faulted(reason))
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
      score.start.start()
      self.reverb.reset()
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
/// leaves the player in Fault; a song end the transport cannot reach leaves
/// it in Fault after the block rendered. `None` is the rendered block, which
/// constructs nothing on the audio thread.
pub fn Player::process(self : Player) -> FaultReason? {
  let size = self.context.block_size()
  let left = self.left
  let right = self.right
  left.fill(0.0)
  right.fill(0.0)
  match self.session {
    Empty | Ready(_) | Paused(_) => return None
    Fault(reason) => return Some(reason)
    Playing(_) | Ended(_, _, _) => ()
  }
  self.scheduler.render_block_with_send(
    left,
    right,
    self.send_left,
    self.send_right,
  )
  if self.scheduler.last_transport_error() is Some(_) {
    self.session = Fault(TransportExhausted)
    left.fill(0.0)
    right.fill(0.0)
    self.scheduler.kill_all_voices()
    return Some(TransportExhausted)
  }
  self.reverb.process(
    self.context,
    self.send_left,
    self.send_right,
    self.wet_left,
    self.wet_right,
  )
  for i in 0..<size {
    left.set(i, (left.get(i) + self.wet_left.get(i)) * self.gain)
    right.set(i, (right.get(i) + self.wet_right.get(i)) * self.gain)
  }
  ignore(@moondsp.sanitize_buffer(left, size))
  ignore(@moondsp.sanitize_buffer(right, size))
  if self.session is Playing(score) {
    match self.scheduler.song_end() {
      Ahead => ()
      Reached(sample, position) =>
        self.session = Ended(score, sample, position.to_double())
      Unreachable => {
        self.session = Fault(SongEndUnreachable)
        return Some(SongEndUnreachable)
      }
    }
  }
  None
}

///|
pub fn Player::left_sample(self : Player, index : Int32) -> Double {
  self.left.get(index)
}

///|
pub fn Player::right_sample(self : Player, index : Int32) -> Double {
  self.right.get(index)
}

///|
/// Change the tempo at the next unrendered sample, keeping the musical
/// position. A change the accepted song cannot take changes nothing.
pub fn Player::set_tempo(self : Player, tempo : Tempo) -> Unit raise TempoError {
  let tempo = tempo.value
  self.session = match self.session {
    Empty | Fault(_) as session => {
      match self.scheduler.set_tempo(tempo) {
        Ok(_) => ()
        Err(Unfit(error)) => raise Unfit(error)
        Err(Transport(_)) => raise TransportRange
      }
      session
    }
    Playing(score) =>
      Playing(score.at_tempo(tempo, @scheduler.PlaybackStart::continue_tempo))
    Paused(score) =>
      Paused(score.at_tempo(tempo, @scheduler.PlaybackStart::continue_tempo))
    Ready(score) =>
      Ready(score.at_tempo(tempo, @scheduler.PlaybackStart::retime_tails))
    Ended(score, position, cycle) =>
      Ended(
        score.at_tempo(tempo, @scheduler.PlaybackStart::retime_tails),
        position,
        cycle,
      )
  }
}

///|
fn[E] AcceptedScore::at_tempo(
  self : AcceptedScore,
  tempo : @scheduler.Tempo,
  retime : (@scheduler.PlaybackStart) -> Result[Unit, E],
) -> AcceptedScore raise TempoError {
  let start = match self.start.with_tempo(tempo) {
    Ok(start) => start
    Err(error) => raise Unfit(error)
  }
  if retime(start) is Err(_) {
    raise TransportRange
  }
  { ..self, start, }
}

///|
/// Set the output gain, clamped to 0..1; a non-finite gain resets it to 0.5.
pub fn Player::set_gain(self : Player, gain : Double) -> Unit {
  self.gain = if gain.is_nan() || gain.is_inf() {
    0.5
  } else {
    Double::min(1.0, Double::max(0.0, gain))
  }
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
      score.start.bpm()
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
/// domain, while Playing or Paused.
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
