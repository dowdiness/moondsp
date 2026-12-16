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
/// Whether `snapshot` can play at `tempo` from the start: a repeating song's
/// repetition lasts at least one block, and a finite song's end lies within
/// the transport. Changes nothing.
pub fn OfflineRenderer::check_fits(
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
pub fn OfflineRenderer::set_tempo(
  self : OfflineRenderer,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if self.playback_state.latest() is Some(raw) {
    self.check_fits({ raw, }, tempo)
  }
  self.retime(tempo)
}

///|
/// Rewind to the beginning after validating the full proposal.
pub fn OfflineRenderer::play(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo? : @transport.Tempo,
) -> Unit raise FitError {
  let tempo = tempo.unwrap_or(self.tempo())
  self.check_fits(snapshot, tempo)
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
pub fn OfflineRenderer::replace(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  tempo? : @transport.Tempo,
) -> Unit raise OfflineEditError {
  let tempo = tempo.unwrap_or(self.tempo())
  self.check_fits(snapshot, tempo) catch {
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
