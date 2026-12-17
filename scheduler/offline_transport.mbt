///|
/// The sample rate the scheduler's clock counts.
pub fn OfflineRenderer::sample_rate(
  self : OfflineRenderer,
) -> @transport.SampleRate {
  self.sample_rate
}

///|
pub fn OfflineRenderer::sample_counter(self : OfflineRenderer) -> Int64 {
  self.clock.sample()
}

///|
/// Current zero-based musical cycle position from the authoritative clock.
pub fn OfflineRenderer::cycle_position(self : OfflineRenderer) -> Double {
  self.clock.position().to_double()
}

///|
/// Current accepted tempo, rounded to the nearest 0.001 BPM.
pub fn OfflineRenderer::bpm(self : OfflineRenderer) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn OfflineRenderer::tempo(self : OfflineRenderer) -> @transport.Tempo {
  self.clock.tempo()
}

///|
fn OfflineRenderer::retime(
  self : OfflineRenderer,
  tempo : @transport.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
  self.active_notes.retime(self.clock)
}

///|
/// Check whether the music can play at this tempo without changing the renderer.
pub fn[M : Playable] OfflineRenderer::check_fits(
  self : OfflineRenderer,
  music : M,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  ignore(self.checked_snapshot(music, tempo))
}

///|
fn[M : Playable] OfflineRenderer::checked_snapshot(
  self : OfflineRenderer,
  music : M,
  tempo : @transport.Tempo,
) -> PlaybackSnapshot raise FitError {
  let snapshot = PlaybackSnapshot(music)
  guard snapshot.raw.can_loop_layers() else { raise InvalidLoopPeriod }
  self.check_timing(snapshot, tempo)
  snapshot
}

///|
fn OfflineRenderer::check_timing(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if snapshot.raw.period() is Some(duration) &&
    duration < self.clock.block_span(self.block_frames, tempo~) {
    raise RepeatShorterThanBlock
  }
  if snapshot.raw.finite_end() is Some(end_) &&
    @transport.reachable(end_) is None {
    raise SongEndOutOfRange
  }
}

///|
/// A caller can conduct a song at a different tempo. Music with no tempo
/// marking continues at the current tempo.
fn[M : Playable] OfflineRenderer::performance(
  self : OfflineRenderer,
  music : M,
  requested : @transport.Tempo?,
) -> (PlaybackSnapshot, @transport.Tempo) raise FitError {
  let snapshot = PlaybackSnapshot(music)
  let tempo = match (requested, snapshot.bpm()) {
    (Some(tempo), _) => tempo
    (None, Some(bpm)) =>
      @transport.Tempo(bpm) catch {
        _ => raise InvalidTempo(bpm)
      }
    (None, None) => self.tempo()
  }
  (self.checked_snapshot(snapshot, tempo), tempo)
}

///|
pub fn OfflineRenderer::set_tempo(
  self : OfflineRenderer,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if self.playback_state.latest() is Some(raw) {
    self.check_timing(PlaybackSnapshot::{ raw, }, tempo)
  }
  self.retime(tempo)
}

///|
/// Play from the beginning. A pattern loops at each entry's own period.
/// A song plays once unless you pass `song.repeat()`. Call `render` to
/// produce audio. If the music cannot play, the current run is unchanged.
pub fn[M : Playable] OfflineRenderer::play(
  self : OfflineRenderer,
  music : M,
  tempo? : @transport.Tempo,
) -> Unit raise FitError {
  let (snapshot, tempo) = self.performance(music, tempo)
  self.rewind(snapshot, tempo)
}

///|
/// Finish an owned recording's score at the next unrendered frame.
/// An attack rounded up to this frame is still waiting for dispatch.
/// Active voices own their gates and control sources independently.
pub impl @cuts.Performance for OfflineRenderer with fn finish_score(self) {
  self.playback_state.reset()
  self.carried_sourced.clear()
}

///|
/// A recording stops at a measured frame. A query can span several
/// repetitions, up to one complete pass per output frame.
#internal(offline_rendering)
pub fn OfflineRenderer::begin_recording(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo~ : @transport.Tempo,
) -> Unit raise FitError {
  if snapshot.raw.period() is Some(period) &&
    period < self.clock.block_span(try! @transport.BlockFrames(1), tempo~) {
    raise RepeatShorterThanFrame
  }
  self.rewind(snapshot, tempo)
}

///|
fn OfflineRenderer::rewind(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo : @transport.Tempo,
) -> Unit {
  self.reset_transport()
  self.clock.set_tempo(tempo)
  self.playback_state.accept(snapshot.raw, self.clock.position())
}

///|
pub(all) suberror OfflineEditError {
  Unfit(FitError)
  ArrangementChanged
}

///|
/// Continue a compatible arrangement at the next unrendered sample.
/// A failed edit leaves the running and pending snapshots untouched.
pub fn[M : Playable] OfflineRenderer::replace(
  self : OfflineRenderer,
  music : M,
  tempo? : @transport.Tempo,
) -> Unit raise OfflineEditError {
  let (snapshot, tempo) = self.performance(music, tempo) catch {
    e => raise Unfit(e)
  }
  guard self.playback_state.continues_as(snapshot.raw) else {
    raise OfflineEditError::ArrangementChanged
  }
  self.playback_state.accept(snapshot.raw, self.clock.position())
  self.retime(tempo)
}

///|
pub fn OfflineRenderer::reset_transport(self : OfflineRenderer) -> Unit {
  self.clear_voices()
  self.clock.reset()
  self.playback_state.reset()
  self.rejected_notes = 0
}

///|
pub fn OfflineRenderer::sample_at(
  self : OfflineRenderer,
  position : @time.Rational,
) -> Int64 raise @transport.ClockExhausted {
  guard @transport.reachable(position) is Some(position) else {
    raise @transport.ClockExhausted
  }
  self.clock.sample_at(position)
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
pub fn OfflineRenderer::song_end(self : OfflineRenderer) -> SongEnd {
  let end = self.playback_state.finite_end()
  guard end is Some(end_) &&
    @transport.reachable(end_) is Some(reachable) &&
    self.clock.has_reached(reachable) else {
    return Ahead
  }
  Reached(self.clock.sample_at(reachable), end_)
}
