///|
pub using @transport {type TransportError}

///|
/// A parsed tempo. Its representation stays inside the scheduler boundary.
pub struct Tempo {
  priv value : @transport.Tempo
}

///|
fn Tempo::Tempo(value : @transport.Tempo) -> Tempo {
  { value, }
}

///|
pub fn Tempo::from_bpm(bpm : Double) -> Result[Tempo, TransportError] {
  @transport.Tempo::from_bpm(bpm).map(value => Tempo(value))
}

///|
pub fn Tempo::bpm(self : Tempo) -> Double {
  self.value.bpm()
}

///|
/// Check a future zero-anchored performance without mutating a scheduler.
pub fn Tempo::sample_at_start(
  self : Tempo,
  position : @pattern.Rational,
  sample_rate~ : Double,
) -> Result[Int64, TransportError] {
  match @transport.Clock::at_start(self.value, sample_rate) {
    Err(error) => Err(error)
    Ok(clock) => clock.sample_at(position)
  }
}

///|
/// Return the exact musical span covered by a number of audio samples.
///
/// The conversion uses the zero-anchored transport clock, preserving the
/// accepted sample-rate checks and millibeats-per-minute precision.
pub fn Tempo::span_for_samples(
  self : Tempo,
  samples : Int32,
  sample_rate~ : Double,
) -> Result[@pattern.Rational, TransportError] {
  let clock = match @transport.Clock::at_start(self.value, sample_rate) {
    Err(error) => return Err(error)
    Ok(clock) => clock
  }
  clock.position(samples.to_int64())
}

///|
/// The fastest tempo the transport accepts.
const FASTEST_BPM : Double = 1000.0

///|
/// The largest audio block a scheduler renders at once.
const LARGEST_BLOCK_SIZE : Int32 = 65536

///|
/// The longest span one block of `block_size` frames at `sample_rate` can
/// query: its span at the fastest tempo, so no later tempo change exceeds it.
/// Fails when the scheduler cannot run blocks of that size at that rate.
pub fn max_query_window_for(
  sample_rate~ : Double,
  block_size~ : Int32,
) -> Result[@pattern.QueryWindow, TransportError] {
  guard block_size >= 1 && block_size <= LARGEST_BLOCK_SIZE else {
    return Err(InvalidBlockSize)
  }
  let fastest_tempo = match @transport.Tempo::from_bpm(FASTEST_BPM) {
    Ok(tempo) => tempo
    Err(error) => return Err(error)
  }
  let block_span = match
    @transport.Clock::at_start(fastest_tempo, sample_rate).bind(clock => {
      clock.position(block_size.to_int64())
    }) {
    Ok(span) => span
    Err(error) => return Err(error)
  }
  guard @pattern.QueryWindow::from_span(block_span) is Some(window) else {
    abort("a block of at least one frame spans positive musical time")
  }
  Ok(window)
}

///|
/// Audio-block frame derived from the scheduler clock.
///
/// `logical_arc` is the rational musical span on the current anchored clock;
/// the sample range identifies where its output will be rendered.
pub struct BlockFrame {
  sample_begin : Int64
  sample_end : Int64
  logical_arc : @pattern.TimeSpan
}

///|
/// Absolute performance/audio time in samples.
pub struct PerformanceTime {
  sample : Int64
}

///|
pub fn PerformanceTime::PerformanceTime(sample : Int64) -> PerformanceTime {
  { sample, }
}

///|
pub fn PatternScheduler::sample_counter(self : PatternScheduler) -> Int64 {
  self.clock.sample()
}

///|
/// Current zero-based musical cycle position from the authoritative clock.
pub fn PatternScheduler::cycle_position(self : PatternScheduler) -> Double {
  self.clock.cycle_position()
}

///|
/// Current accepted tempo, rounded to the nearest 0.001 BPM.
pub fn PatternScheduler::bpm(self : PatternScheduler) -> Double {
  self.clock.tempo().bpm()
}

///|
/// Current block frame without advancing the scheduler clock.
pub fn PatternScheduler::current_block(
  self : PatternScheduler,
) -> Result[BlockFrame, TransportError] {
  let next = match self.clock.advance(self.ctx.block_size()) {
    Ok(next) => next
    Err(e) => return Err(e)
  }
  Ok({
    sample_begin: self.clock.sample(),
    sample_end: next.sample(),
    logical_arc: @pattern.TimeSpan(
      self.clock.position(self.clock.sample()).unwrap(),
      next.position(next.sample()).unwrap(),
    ),
  })
}

///|
fn PatternScheduler::render_frame(
  self : PatternScheduler,
  left : @moondsp.AudioBuffer,
  right : @moondsp.AudioBuffer,
) -> BlockFrame? {
  match self.current_block() {
    Ok(frame) => Some(frame)
    Err(e) => {
      self.last_error = Some(e)
      left.fill(0.0)
      right.fill(0.0)
      self.kill_all_voices()
      self.active_notes.clear()
      None
    }
  }
}

///|
/// An all-or-none tempo update plan. Plans never escape this serialized
/// operation; applying one only assigns already-computed state.
priv struct TempoPlan {
  clock : @transport.Clock
  deadlines : Array[Int64?]
}

///|
fn PatternScheduler::tempo_plan(
  self : PatternScheduler,
  tempo : Tempo,
  end_ : @pattern.Rational?,
) -> Result[TempoPlan, TransportError] {
  let proposed = self.clock.with_tempo(tempo.value)
  match proposed.advance(self.ctx.block_size()) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if end_ is Some(position) {
    match proposed.sample_at(position) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let deadlines = match
    self.active_notes.compute_retime(end_ => proposed.sample_at(end_)) {
    Err(e) => return Err(e)
    Ok(deadlines) => deadlines
  }
  Ok({ clock: proposed, deadlines, })
}

///|
fn PatternScheduler::apply_tempo_plan(
  self : PatternScheduler,
  plan : TempoPlan,
) -> Unit {
  self.clock = plan.clock
  self.active_notes.apply_retime(plan.deadlines)
}

///|
/// Why a snapshot cannot play at a tempo on this scheduler.
#derive(Eq, Debug)
pub(all) enum FitError {
  /// A repeating song's repetition is shorter than one audio block.
  RepeatShorterThanBlock
  /// A finite song's end lies beyond the transport's range.
  SongEndOutOfRange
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
  }
}

///|
/// Whether `snapshot` can play at `tempo` from the start: a repeating song's
/// repetition lasts at least one block, and a finite song's end lies within
/// the transport. Changes nothing.
pub fn PatternScheduler::check_fits(
  self : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : Tempo,
) -> Result[Unit, FitError] {
  if snapshot.raw.period() is Some(period) {
    let block = self.clock.block_span(self.block_frames, tempo.value)
    if period < block {
      return Err(RepeatShorterThanBlock)
    }
  }
  if snapshot.raw.finite_end() is Some(end_) &&
    self.clock.reset().with_tempo(tempo.value).sample_at(end_) is Err(_) {
    return Err(SongEndOutOfRange)
  }
  Ok(())
}

///|
pub(all) enum TempoError {
  Unfit(FitError)
  Transport(TransportError)
}

///|
/// Change tempo at the next unrendered sample, retaining musical position.
/// The latest snapshot must fit, and live deadlines must remain representable.
pub fn PatternScheduler::set_tempo(
  self : PatternScheduler,
  tempo : Tempo,
) -> Result[Unit, TempoError] {
  let latest = self.playback_state.latest()
  if latest is Some(raw) {
    match self.check_fits({ raw, }, tempo) {
      Err(error) => return Err(Unfit(error))
      Ok(_) => ()
    }
  }
  match self.tempo_plan(tempo, latest.bind(raw => raw.finite_end())) {
    Err(e) => Err(Transport(e))
    Ok(plan) => {
      self.apply_tempo_plan(plan)
      Ok(())
    }
  }
}

///|
pub(all) enum PlaybackAdmissionError {
  /// A song arranged differently cannot replace the playing one without a
  /// restart: its started occurrences would stay silent.
  ArrangementChanged
  /// The snapshot cannot play at the tempo; see `check_fits`.
  Unfit(FitError)
  MaterialLimit
  Transport(TransportError)
}

///|
/// A reusable zero-anchored start, bound to the scheduler that admitted it.
pub struct PlaybackStart {
  priv owner : PatternScheduler
  priv snapshot : PlaybackSnapshot
  priv clock : @transport.Clock
}

///|
pub(all) enum PlaybackStartError {
  Unfit(FitError)
  MaterialLimit
}

///|
pub fn PatternScheduler::prepare_start(
  self : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : Tempo,
  material_limit~ : Int32,
) -> Result[PlaybackStart, PlaybackStartError] {
  guard snapshot.material_count() <= material_limit else {
    return Err(MaterialLimit)
  }
  match self.check_fits(snapshot, tempo) {
    Err(error) => Err(Unfit(error))
    Ok(_) =>
      Ok({
        owner: self,
        snapshot,
        clock: self.clock.reset().with_tempo(tempo.value),
      })
  }
}

///|
pub fn PlaybackStart::with_tempo(
  self : PlaybackStart,
  tempo : Tempo,
) -> Result[PlaybackStart, FitError] {
  match self.owner.check_fits(self.snapshot, tempo) {
    Err(error) => Err(error)
    Ok(_) => Ok({ ..self, clock: self.clock.with_tempo(tempo.value), })
  }
}

///|
pub fn PlaybackStart::bpm(self : PlaybackStart) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn PlaybackStart::continue_tempo(
  self : PlaybackStart,
) -> Result[Unit, TransportError] {
  self.owner
  .tempo_plan(Tempo(self.clock.tempo()), self.snapshot.finite_end())
  .map(plan => self.owner.apply_tempo_plan(plan))
}

///|
pub fn PlaybackStart::retime_tails(
  self : PlaybackStart,
) -> Result[Unit, TransportError] {
  self.owner
  .tempo_plan(Tempo(self.clock.tempo()), None)
  .map(plan => self.owner.apply_tempo_plan(plan))
}

///|
pub fn PlaybackStart::start(self : PlaybackStart) -> Unit {
  let owner = self.owner
  owner.reset_transport_and_kill_notes()
  owner.clock = self.clock
  owner.previous_clock = self.clock
  owner.accept_playback_snapshot(self.snapshot)
}

///|
/// Atomically accept bounded material state and tempo.
/// Rejection leaves the clock, accepted snapshot, and note deadlines intact.
/// The limit covers both retained entries and a future repetition's entries.
pub fn PatternScheduler::accept_playback(
  self : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : Tempo,
  material_limit~ : Int32,
) -> Result[Unit, PlaybackAdmissionError] {
  guard self.playback_state.continues_as(snapshot.raw) else {
    return Err(ArrangementChanged)
  }
  match self.check_fits(snapshot, tempo) {
    Err(error) => return Err(Unfit(error))
    Ok(_) => ()
  }
  let plan = match self.tempo_plan(tempo, snapshot.raw.finite_end()) {
    Err(error) => return Err(Transport(error))
    Ok(plan) => plan
  }
  let now = match plan.clock.position(plan.clock.sample()) {
    Err(error) => return Err(Transport(error))
    Ok(now) => now
  }
  guard self.playback_state.prepare_acceptance(
      snapshot.raw,
      now,
      material_limit~,
      restart=false,
    )
    is Some(playback) else {
    return Err(MaterialLimit)
  }
  self.apply_tempo_plan(plan)
  self.playback_state.install_acceptance(playback)
  Ok(())
}

///|
pub fn PatternScheduler::last_transport_error(
  self : PatternScheduler,
) -> TransportError? {
  self.last_error
}

///|
pub fn PatternScheduler::sample_at(
  self : PatternScheduler,
  position : @pattern.Rational,
) -> Result[Int64, TransportError] {
  self.clock.sample_at(position)
}

///|
fn PatternScheduler::advance_block(self : PatternScheduler) -> Unit {
  match self.clock.advance(self.ctx.block_size()) {
    Ok(clock) => self.clock = clock
    Err(e) => self.last_error = Some(e)
  }
}

///|
/// Reset the transport to the beginning and forget tracked active notes.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.clock = self.clock.reset()
  self.previous_clock = self.clock
  self.previous_events = []
  self.last_error = None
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
pub fn PatternScheduler::kill_all_voices(self : PatternScheduler) -> Unit {
  for pool in self.pools {
    pool.kill_all()
  }
}

///|
/// Reset the transport and immediately kill every instrument's voices.
pub fn PatternScheduler::reset_transport_and_kill_notes(
  self : PatternScheduler,
) -> Unit {
  self.kill_all_voices()
  self.reset_transport()
}

///|
/// Where the latest accepted snapshot stands against its finite end.
pub(all) enum SongEnd {
  /// It has no finite end, or the transport has not reached it.
  Ahead
  /// The transport reached the end, at this sample and musical position.
  Reached(Int64, @pattern.Rational)
  /// The end lies beyond the transport's range.
  Unreachable
}

///|
/// Whether the transport has reached the latest accepted snapshot's finite
/// end. Allocates nothing until it is reached.
pub fn PatternScheduler::song_end(self : PatternScheduler) -> SongEnd {
  guard self.playback_state.finite_end() is Some(end_) else { return Ahead }
  match self.clock.sample_at(end_) {
    Ok(sample) if self.clock.sample() >= sample => Reached(sample, end_)
    Ok(_) => Ahead
    Err(_) => Unreachable
  }
}
