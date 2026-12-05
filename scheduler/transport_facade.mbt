///|
pub using @transport {type TransportError}

///|
/// A tempo outside 0.001..1000 BPM.
#derive(Eq, Debug)
pub suberror TempoOutOfRange

///|
pub extend TempoOutOfRange with Eq::{not_equal, equal}

///|
pub extend TempoOutOfRange with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn TempoOutOfRange::message(self : TempoOutOfRange) -> String {
  ignore(self)
  "tempo must be 0.001..1000 BPM"
}

///|
/// A tempo the transport plays: 0.001..1000 BPM, rounded to the nearest
/// 0.001 BPM (ties upward). Its representation stays inside the scheduler.
pub struct Tempo {
  priv value : @transport.Tempo
}

///|
/// `bpm` beats per minute, or `TempoOutOfRange` outside 0.001..1000.
pub fn Tempo::Tempo(bpm : Double) -> Tempo raise TempoOutOfRange {
  guard bpm >= 0.001 && bpm <= 1000.0 else { raise TempoOutOfRange }
  { value: @transport.Tempo((bpm * 1000.0 + 0.5).to_int64()), }
}

///|
pub fn Tempo::bpm(self : Tempo) -> Double {
  self.value.bpm()
}

///|
/// The sample a zero-anchored performance at this tempo reaches `position`.
pub fn Tempo::sample_at_start(
  self : Tempo,
  position : @pattern.Rational,
  sample_rate~ : Double,
) -> Int64 raise TransportError {
  @transport.Clock::at_start(self.value, sample_rate)
  .sample_at(position)
  .unwrap_or_error()
}

///|
/// The exact musical span `samples` audio samples cover at this tempo, on
/// the zero-anchored clock.
pub fn Tempo::span_for_samples(
  self : Tempo,
  samples : Int32,
  sample_rate~ : Double,
) -> @pattern.Rational raise TransportError {
  @transport.Clock::at_start(self.value, sample_rate).position(
    samples.to_int64(),
  )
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
/// Raises when the scheduler cannot run blocks of that size at that rate.
pub fn max_query_window_for(
  sample_rate~ : Double,
  block_size~ : Int32,
) -> @pattern.QueryWindow raise TransportError {
  guard block_size >= 1 && block_size <= LARGEST_BLOCK_SIZE else {
    raise InvalidBlockSize
  }
  let fastest_tempo = Tempo(FASTEST_BPM) catch {
    _ => abort("the fastest tempo is in range")
  }
  let block_span = fastest_tempo.span_for_samples(block_size, sample_rate~)
  guard @pattern.QueryWindow::from_span(block_span) is Some(window) else {
    abort("a block of at least one frame spans positive musical time")
  }
  window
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
/// An all-or-none tempo update plan. Plans never escape this serialized
/// operation; applying one only assigns already-computed state.
priv struct TempoPlan {
  clock : @transport.Clock
  deadlines : Array[Int64?]
}

///|
fn PatternScheduler::tempo_plan(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> TempoPlan raise TransportError {
  let proposed = self.clock.with_tempo(tempo)
  let deadlines = self.active_notes
    .compute_retime(end_ => proposed.sample_at(end_))
    .unwrap_or_error()
  { clock: proposed, deadlines, }
}

///|
fn PatternScheduler::apply_tempo_plan(
  self : PatternScheduler,
  plan : TempoPlan,
) -> Unit {
  self.clock.assign(plan.clock)
  self.active_notes.apply_retime(plan.deadlines)
}

///|
/// Why a snapshot cannot play at a tempo on this scheduler.
#derive(Eq, Debug)
pub(all) suberror FitError {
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
) -> Unit raise FitError {
  if snapshot.raw.period() is Some(period) &&
    period < self.clock.block_span(self.block_frames, tempo.value) {
    raise RepeatShorterThanBlock
  }
  if snapshot.raw.finite_end() is Some(end_) && !self.clock.can_reach(end_) {
    raise SongEndOutOfRange
  }
}

///|
pub(all) suberror TempoError {
  Unfit(FitError)
  Transport(TransportError)
}

///|
/// Change tempo at the next unrendered sample, retaining musical position.
/// The latest snapshot must fit, and live deadlines must remain representable.
/// A refused change changes nothing.
pub fn PatternScheduler::set_tempo(
  self : PatternScheduler,
  tempo : Tempo,
) -> Unit raise TempoError {
  if self.playback_state.latest() is Some(raw) {
    self.check_fits({ raw, }, tempo) catch {
      error => raise TempoError::Unfit(error)
    }
  }
  let plan = self.tempo_plan(tempo.value) catch {
    error => raise TempoError::Transport(error)
  }
  self.apply_tempo_plan(plan)
}

///|
pub(all) suberror PlaybackAdmissionError {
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
pub(all) suberror PlaybackStartError {
  Unfit(FitError)
  MaterialLimit
}

///|
pub fn PatternScheduler::prepare_start(
  self : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : Tempo,
  material_limit~ : Int32,
) -> PlaybackStart raise PlaybackStartError {
  guard snapshot.material_count() <= material_limit else {
    raise PlaybackStartError::MaterialLimit
  }
  self.check_fits(snapshot, tempo) catch {
    error => raise PlaybackStartError::Unfit(error)
  }
  { owner: self, snapshot, clock: self.clock.reset().with_tempo(tempo.value), }
}

///|
pub fn PlaybackStart::with_tempo(
  self : PlaybackStart,
  tempo : Tempo,
) -> PlaybackStart raise FitError {
  self.owner.check_fits(self.snapshot, tempo)
  { ..self, clock: self.clock.with_tempo(tempo.value), }
}

///|
pub fn PlaybackStart::bpm(self : PlaybackStart) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn PlaybackStart::retime(self : PlaybackStart) -> Unit raise TransportError {
  self.owner.apply_tempo_plan(self.owner.tempo_plan(self.clock.tempo()))
}

///|
pub fn PlaybackStart::start(self : PlaybackStart) -> Unit {
  let owner = self.owner
  owner.reset_transport_and_kill_notes()
  owner.clock.assign(self.clock)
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
) -> Unit raise PlaybackAdmissionError {
  guard self.playback_state.continues_as(snapshot.raw) else {
    raise ArrangementChanged
  }
  self.check_fits(snapshot, tempo) catch {
    error => raise PlaybackAdmissionError::Unfit(error)
  }
  let plan = self.tempo_plan(tempo.value) catch {
    error => raise PlaybackAdmissionError::Transport(error)
  }
  guard self.playback_state.prepare_acceptance(
      snapshot.raw,
      plan.clock.now(),
      material_limit~,
      restart=false,
    )
    is Some(playback) else {
    raise PlaybackAdmissionError::MaterialLimit
  }
  self.apply_tempo_plan(plan)
  self.playback_state.install_acceptance(playback)
}

///|
pub fn PatternScheduler::sample_at(
  self : PatternScheduler,
  position : @pattern.Rational,
) -> Int64 raise TransportError {
  self.clock.sample_at(position).unwrap_or_error()
}

///|
/// Reset the transport to the beginning and forget tracked active notes.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.clock.assign(self.clock.reset())
  self.carried.clear()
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
}

///|
/// Whether the transport has reached the latest accepted snapshot's finite
/// end. Allocates nothing until it is reached.
pub fn PatternScheduler::song_end(self : PatternScheduler) -> SongEnd {
  guard self.playback_state.finite_end() is Some(end_) &&
    self.clock.reached(end_) is Some(sample) else {
    return Ahead
  }
  Reached(sample, end_)
}
