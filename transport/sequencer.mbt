///|
/// A single track with a private clock. Read steps from `track` using the
/// `Block` returned by `next_block`.
pub struct Sequencer[T] {
  priv clock : Clock
  track : Track[T]
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Steps[T],
  tempo : @meter.Tempo,
  sample_rate~ : @meter.SampleRate,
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
pub fn[T] Sequencer::is_running(self : Sequencer[T]) -> Bool {
  self.clock.is_running()
}

///|
pub fn[T] Sequencer::set_tempo(
  self : Sequencer[T],
  tempo : @meter.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
}

///|
/// `Clock::next_block` on the private clock.
pub fn[T] Sequencer::next_block(
  self : Sequencer[T],
  frames : @meter.BlockFrames,
) -> Block? {
  self.clock.next_block(frames)
}
