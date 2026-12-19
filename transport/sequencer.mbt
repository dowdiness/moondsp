///|
/// A single track with a private clock. Read events from `track`.
/// Advancing the clock and opening the track's block form one operation.
pub struct Sequencer[T] {
  priv clock : Clock
  track : Track[T]
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Steps[T],
  tempo : Tempo,
  sample_rate~ : SampleRate,
  timing~ : Timing = Timing::straight(),
) -> Sequencer[T] {
  let clock = Clock::at_start(tempo, sample_rate)
  { clock, track: Track(steps, clock, timing~), }
}

///|
pub fn[T] Sequencer::start(self : Sequencer[T]) -> Unit {
  self.clock.start()
}

///|
pub fn[T] Sequencer::stop(self : Sequencer[T]) -> Unit {
  self.clock.stop()
}

///|
pub fn[T] Sequencer::set_tempo(self : Sequencer[T], tempo : Tempo) -> Unit {
  self.clock.set_tempo(tempo)
}

///|
pub fn[T] Sequencer::timing(self : Sequencer[T]) -> Timing {
  self.track.timing()
}

///|
pub fn[T] Sequencer::set_timing(self : Sequencer[T], timing : Timing) -> Unit {
  self.track.set_timing(timing)
}

///|
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> BlockStatus {
  guard self.clock.running else { return Ready }
  guard self.track.can_begin_block() else { return BlockUnread }
  guard self.clock.begin_block(frames) is Completed else {
    return ClockExhausted
  }
  self.track.begin_block()
}
