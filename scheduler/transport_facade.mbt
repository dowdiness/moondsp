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
  self.clock.position_num().to_double() / self.clock.position_den().to_double()
}

///|
/// Current accepted tempo, rounded to the nearest 0.001 BPM.
pub fn PatternScheduler::bpm(self : PatternScheduler) -> Double {
  self.clock.tempo().bpm()
}

///|
fn PatternScheduler::retime(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
  self.active_notes.retime(end_ => self.clock.sample_at(end_))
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
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if snapshot.raw.period() is Some(period) &&
    period < self.clock.block_span(self.block_frames, tempo~) {
    raise RepeatShorterThanBlock
  }
  if snapshot.raw.finite_end() is Some(end_) &&
    @transport.reachable(end_) is None {
    raise SongEndOutOfRange
  }
}

///|
pub fn PatternScheduler::set_tempo(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if self.playback_state.latest() is Some(raw) {
    self.check_fits({ raw, }, tempo)
  }
  self.retime(tempo)
}

///|
pub(all) suberror ReplaceError {
  /// A song arranged differently cannot replace the playing one without a
  /// restart: its started occurrences would stay silent.
  ArrangementChanged
  MaterialLimit
}

///|
/// A snapshot at a tempo that fits the scheduler it is bound to; it starts
/// from zero or replaces the scheduler's playback, any number of times.
pub struct Playback {
  priv owner : PatternScheduler
  priv snapshot : PlaybackSnapshot
  priv tempo : @transport.Tempo
  priv material_limit : Int32
}

///|
pub(all) suberror PlaybackError {
  Unfit(FitError)
  MaterialLimit
}

///|
pub fn Playback::Playback(
  owner : PatternScheduler,
  snapshot : PlaybackSnapshot,
  tempo : @transport.Tempo,
  material_limit~ : Int32,
) -> Playback raise PlaybackError {
  guard snapshot.material_count() <= material_limit else {
    raise PlaybackError::MaterialLimit
  }
  owner.check_fits(snapshot, tempo) catch {
    error => raise PlaybackError::Unfit(error)
  }
  { owner, snapshot, tempo, material_limit, }
}

///|
pub fn Playback::with_tempo(
  self : Playback,
  tempo : @transport.Tempo,
) -> Playback raise FitError {
  self.owner.check_fits(self.snapshot, tempo)
  { ..self, tempo, }
}

///|
pub fn Playback::bpm(self : Playback) -> Double {
  self.tempo.bpm()
}

///|
pub fn Playback::retime(self : Playback) -> Unit {
  self.owner.retime(self.tempo)
}

///|
fn Playback::rewind(self : Playback) -> PatternScheduler {
  let owner = self.owner
  owner.reset_transport_and_kill_notes()
  owner.clock.set_tempo(self.tempo)
  owner
}

///|
pub fn Playback::start(self : Playback) -> Unit {
  let owner = self.rewind()
  owner.accept_playback_snapshot(self.snapshot)
}

///|
/// Start before the first song part, skipping only complete, provably silent
/// blocks. Keep the original sample grid and leave the first onset in a
/// processed block even when it rounds forward onto a block boundary.
pub fn Playback::start_skipping_leading_silence(
  self : Playback,
  before~ : UInt32,
) -> Int64 raise @transport.ClockExhausted {
  let owner = self.rewind()
  let first = self.snapshot.raw.first_part_start().bind(@transport.reachable)
  let skip = match first {
    Some(first) =>
      (owner.clock.sample_at(first) - 1L).max(0L).min(before.to_int64())
    None => 0L
  }
  let size = owner.ctx.block_size().to_int64()
  let skipped = skip / size * size
  if skipped > 0L &&
    owner.clock.advance(skipped.to_int().reinterpret_as_uint()) is Exhausted {
    raise @transport.ClockExhausted
  }
  owner.accept_playback_snapshot(self.snapshot)
  skipped
}

///|
/// Replace the scheduler's playback with this snapshot and tempo, without
/// rewinding. Refusal leaves the clock, accepted snapshot, and note
/// deadlines intact. The limit covers both retained entries and a future
/// repetition's entries.
pub fn Playback::replace(self : Playback) -> Unit raise ReplaceError {
  let owner = self.owner
  guard owner.playback_state.continues_as(self.snapshot.raw) else {
    raise ArrangementChanged
  }
  guard owner.playback_state.prepare_acceptance(
      self.snapshot.raw,
      @time.Rational(owner.clock.position_num(), owner.clock.position_den()),
      material_limit=self.material_limit,
    )
    is Some(proposed) else {
    raise MaterialLimit
  }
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
/// Reset the transport to the beginning and forget tracked active notes.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.clock.reset()
  self.carried_sourced.clear()
  self.carried_whole.clear()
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
pub fn PatternScheduler::kill_all_voices(self : PatternScheduler) -> Unit {
  for pool in self.pools {
    pool.silence_all()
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
  Reached(Int64, @time.Rational)
}

///|
/// Whether the transport has reached the latest accepted snapshot's finite
/// end. Allocates nothing until it is reached.
pub fn PatternScheduler::song_end(self : PatternScheduler) -> SongEnd {
  guard self.playback_state.finite_end() is Some(end_) &&
    @transport.reachable(end_) is Some(reachable) &&
    self.clock.has_reached(reachable) else {
    return Ahead
  }
  Reached(self.clock.sample_at(reachable), end_)
}
