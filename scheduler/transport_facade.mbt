///|
/// The fastest tempo the transport accepts.
const FASTEST_BPM : Double = 1000.0

///|
/// Why a scheduler cannot run a context's format.
#derive(Eq, Debug)
pub(all) suberror UnsupportedFormat {
  /// Not a whole number of hertz from 1 through 384000.
  UnsupportedSampleRate
  /// Not from 1 through 65536 frames.
  UnsupportedBlockSize
}

///|
pub extend UnsupportedFormat with Eq::{not_equal, equal}

///|
pub extend UnsupportedFormat with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The longest span one block of `frames` at `sample_rate` can query: its span
/// at the fastest tempo, so no later tempo change exceeds it.
pub fn max_query_window_for(
  sample_rate~ : @transport.SampleRate,
  frames~ : @transport.BlockFrames,
) -> @pattern.QueryWindow {
  let fastest_tempo = @transport.Tempo(FASTEST_BPM) catch {
    _ => abort("the fastest tempo is in range")
  }
  let block_span = @transport.Clock::at_start(fastest_tempo, sample_rate).block_span(
    frames,
  )
  guard @pattern.QueryWindow::from_span(block_span) is Some(window) else {
    abort("a block of at least one frame spans positive musical time")
  }
  window
}

///|
/// The sample rate the scheduler's clock counts.
pub fn PatternScheduler::sample_rate(
  self : PatternScheduler,
) -> @transport.SampleRate {
  self.sample_rate
}

///|
pub fn PatternScheduler::sample_counter(self : PatternScheduler) -> Int64 {
  self.clock.sample()
}

///|
/// Current zero-based musical cycle position from the authoritative clock.
pub fn PatternScheduler::cycle_position(self : PatternScheduler) -> Double {
  self.clock.position().to_double()
}

///|
/// Current accepted tempo, rounded to the nearest 0.001 BPM.
pub fn PatternScheduler::bpm(self : PatternScheduler) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn PatternScheduler::tempo(self : PatternScheduler) -> @transport.Tempo {
  self.clock.tempo()
}

///|
fn PatternScheduler::retime(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
  self.active_notes.retime(self.clock)
  if @read.current(self.compiled.run) is Some(_) || self.compiled.end is Some(_) {
    for slots in self.compiled.voices {
      for row in slots {
        if row.gated && !row.held {
          row.retime(self.clock)
        }
      }
    }
  }
}

///|
/// Why a snapshot cannot play at a tempo on this scheduler.
#derive(Eq, Debug)
pub(all) suberror FitError {
  /// A repeating song's repetition is shorter than one audio block.
  RepeatShorterThanBlock
  /// A finite song's end lies beyond the transport's range.
  SongEndOutOfRange
  EvaluationLimit
}

///|
pub extend FitError with Eq::{not_equal, equal}

///|
pub extend FitError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn FitError::message(self : FitError) -> String {
  match self {
    RepeatShorterThanBlock => "repeated song must span at least one audio block"
    SongEndOutOfRange => "song end exceeds transport range"
    EvaluationLimit => "score exceeds the control evaluation budget"
  }
}

///|
/// Whether `snapshot` can play at `tempo` from the start: a repeating song's
/// repetition lasts at least one block, and a finite song's end lies within
/// the transport. Changes nothing.
pub fn PatternScheduler::check_fits(
  self : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  self.fit_period(snapshot.raw.period(), tempo)
  ignore(endpoint(snapshot.raw.finite_end()))
}

///|
pub fn PatternScheduler::set_tempo(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if @read.current(self.compiled.run) is Some(program) {
    guard @read.fits_tempo(program, tempo) else { raise RepeatShorterThanBlock }
  } else if self.playback_state.latest() is Some(raw) {
    self.check_fits({ raw, }, tempo)
  }
  self.retime(tempo)
}

///|
pub(all) suberror ReplaceError {
  /// A different arrangement requires a new run.
  ArrangementChanged
  EvaluationLimit
}

///|
/// A snapshot at a tempo that fits the scheduler it is bound to; it starts
/// from zero or replaces the scheduler's playback, any number of times.
#valtype
pub struct Playable {
  music : Music
  priv tempo : @transport.Tempo
}

///|
pub struct Music {
  priv owner : PatternScheduler
  priv source : PlaybackSource
  priv length : Length
}

///|
priv enum Length {
  Continuous
  Once(@transport.Reachable)
  Loop(@time.Rational)
}

///|
fn endpoint(end : @time.Rational?) -> Length raise FitError {
  guard end is Some(end) else { return Continuous }
  guard @transport.reachable(end) is Some(at) else { raise SongEndOutOfRange }
  Once(at)
}

///|
fn bind(
  owner : PatternScheduler,
  source : PlaybackSource,
  period : @time.Rational?,
  end : @time.Rational?,
  tempo : @transport.Tempo,
) -> Playable raise FitError {
  owner.fit_period(period, tempo)
  let length = match period {
    Some(p) => Loop(p)
    None => endpoint(end)
  }
  { music: { owner, source, length, }, tempo, }
}

///|
pub struct EndPosition {
  priv mut sample : Int64
  priv mut cycle : Double
}

///|
pub fn EndPosition::EndPosition() -> EndPosition {
  { sample: 0L, cycle: 0.0, }
}

///|
pub fn EndPosition::sample(self : EndPosition) -> Int64 {
  self.sample
}

///|
pub fn EndPosition::cycle(self : EndPosition) -> Double {
  self.cycle
}

///|
pub fn Music::capture_end(self : Music, end : EndPosition) -> Bool {
  guard self.length is Once(at) else { return false }
  let clock = self.owner.clock
  guard clock.has_reached(at) else { return false }
  end.sample = clock.sample_at(at)
  end.cycle = at.0.to_double()
  true
}

///|
priv enum PlaybackSource {
  Document(PlaybackSnapshot)
  Compiled(@session.BoundScore[PatternScheduler])
}

///|
fn PatternScheduler::fit_period(
  self : PatternScheduler,
  period : @time.Rational?,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if period is Some(duration) &&
    duration < self.clock.block_span(self.block_frames, tempo~) {
    raise RepeatShorterThanBlock
  }
}

///|
pub fn destination(
  _key : @port.Key,
  self : PatternScheduler,
) -> @port.Destination[PatternScheduler] {
  @port.Destination(@session.destination(self, self.compiled.session))
}

///|
pub fn at(
  input : @port.Candidate[PatternScheduler],
  tempo : @transport.Tempo,
) -> Playable raise FitError {
  let candidate = input.0
  let owner = @session.owner(candidate)
  let program = @session.program(candidate)
  guard @read.fits_tempo(program, tempo) else { raise RepeatShorterThanBlock }
  let length = endpoint(@read.finite_end(program))
  if owner.compiled.reserved(program, false) > @read.READ_LIMIT.to_int64() {
    raise FitError::EvaluationLimit
  }
  { music: { owner, source: Compiled(candidate), length, }, tempo, }
}

///|
pub(all) suberror PlaybackError {
  Unfit(FitError)
  MaterialLimit
}

///|
pub fn Playable::Playable(
  owner : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : @transport.Tempo,
  material_limit~ : Int32,
) -> Playable raise PlaybackError {
  guard snapshot.material_count() <= material_limit else {
    raise PlaybackError::MaterialLimit
  }
  bind(
    owner,
    Document(snapshot),
    snapshot.raw.period(),
    snapshot.raw.finite_end(),
    tempo,
  ) catch {
    error => raise PlaybackError::Unfit(error)
  }
}

///|
pub fn Playable::with_tempo(
  self : Playable,
  tempo : @transport.Tempo,
) -> Playable raise FitError {
  match self.music.source {
    Compiled(m) => {
      guard @read.fits_tempo(@session.program(m), tempo) else {
        raise RepeatShorterThanBlock
      }
    }
    Document(_) =>
      if self.music.length is Loop(p) {
        self.music.owner.fit_period(Some(p), tempo)
      }
  }
  { ..self, tempo, }
}

///|
pub fn Playable::bpm(self : Playable) -> Double {
  self.tempo.bpm()
}

///|
pub fn comparison(
  _key : @port.Key,
  next : Playable,
) -> @port.Pair raise ReplaceError {
  guard next.music.source is Compiled(m) &&
    @read.current(next.music.owner.compiled.run) is Some(base) else {
    raise ArrangementChanged
  }
  { base, next: @session.program(m), }
}

///|
fn Playable::rewind(self : Playable) -> PatternScheduler {
  let owner = self.music.owner
  owner.reset_transport()
  owner.clock.set_tempo(self.tempo)
  owner
}

///|
pub fn start(self : Playable) -> Unit {
  self.install(self.rewind())
}

///|
fn Playable::install(self : Playable, owner : PatternScheduler) -> Unit {
  match self.music.source {
    Document(s) => owner.accept_playback_snapshot(s)
    Compiled(m) => owner.compiled.start(m)
  }
}

///|
/// Start before the first song part, skipping only complete, provably silent
/// blocks. Keep the original sample grid and leave the first onset in a
/// processed block even when it rounds forward onto a block boundary.
pub fn start_skipping_leading_silence(
  self : Playable,
  max_skip_frames~ : UInt32,
) -> Int64 raise @transport.ClockExhausted {
  let owner = self.rewind()
  let first = (match self.music.source {
    Document(s) => s.raw.first_part_start()
    Compiled(m) => @read.first_part(@session.program(m))
  }).bind(@transport.reachable)
  let skip = match first {
    Some(first) =>
      (owner.clock.sample_at(first) - 1L)
      .max(0L)
      .min(max_skip_frames.to_int64())
    None => 0L
  }
  let size = owner.ctx.block_size().to_int64()
  let skipped = skip / size * size
  if skipped > 0L &&
    owner.clock.advance(skipped.to_int().reinterpret_as_uint()) is Exhausted {
    raise @transport.ClockExhausted
  }
  self.install(owner)
  skipped
}

///|
/// Replace the scheduler's playback with this snapshot and tempo, without
/// rewinding. Refusal leaves the clock, accepted snapshot, and note
/// deadlines intact. Only the incoming score occupies the material table.
pub fn switch_score(
  self : Playable,
  comparison : @port.Comparison,
) -> @port.Decision {
  let edit = comparison.0
  let owner = self.music.owner
  guard self.music.source is Compiled(candidate) else {
    return InvalidComparison
  }
  guard @read.compatible(edit) else { return RestartRequired }
  if owner.compiled.reserved(@session.program(candidate), true) >
    @read.READ_LIMIT.to_int64() {
    return EvaluationLimit
  }
  guard owner.compiled.replace(edit, candidate) else {
    return InvalidComparison
  }
  owner.retime(self.tempo)
  Accepted
}

///|
pub fn replace(self : Playable) -> Unit raise ReplaceError {
  let owner = self.music.owner
  guard self.music.source is Document(snapshot) &&
    @read.current(owner.compiled.run) is None &&
    owner.playback_state.continues_as(snapshot.raw) else {
    raise ArrangementChanged
  }
  let proposed = owner.playback_state.prepare_acceptance(
    snapshot.raw,
    owner.clock.position(),
  )
  owner.retime(self.tempo)
  owner.playback_state.install_acceptance(proposed)
}

///|
pub fn PatternScheduler::sample_at(
  self : PatternScheduler,
  position : @time.Rational,
) -> Int64 raise @transport.ClockExhausted {
  guard @transport.reachable(position) is Some(position) else {
    raise @transport.ClockExhausted
  }
  self.clock.sample_at(position)
}

///|
/// Silence the old performance before retiring any of its bindings.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.silence_all_voices()
  self.compiled.reset()
  self.clock.reset()
  self.carried_sourced.clear()
  self.query_events.clear()
  self.duck_envelope.reset()
  self.active_notes.clear()
  self.playback_state.reset()
  self.rejected_notes = 0
}

///|
/// Immediately silence every voice of every instrument, including releases.
///
/// WHY whole-pool kill: active-note tracking removes a note as soon as
/// gate-off is sent, while the voice may keep releasing for a few blocks.
/// Restarts need a hard boundary so old releases or templates cannot leak
/// into the next performance.
pub fn PatternScheduler::silence_all_voices(self : PatternScheduler) -> Unit {
  self.following.forget_all()
  for pool in self.pools {
    pool.silence_all()
  }
}

///|
/// Where the latest accepted snapshot stands against its finite end.
pub(all) enum SongEnd {
  /// It has no finite end, or the transport has not reached it.
  Ahead
  /// The transport reached the end, at this sample and musical position.
  Reached(Int64, @time.Rational)
}

///|
/// Whether the transport has reached the latest accepted snapshot's finite
/// end. Allocates nothing until it is reached.
pub fn PatternScheduler::song_end(self : PatternScheduler) -> SongEnd {
  let end = if self.compiled.end is Some(_) {
    self.compiled.end
  } else {
    self.playback_state.finite_end()
  }
  guard end is Some(end_) &&
    @transport.reachable(end_) is Some(reachable) &&
    self.clock.has_reached(reachable) else {
    return Ahead
  }
  Reached(self.clock.sample_at(reachable), end_)
}
