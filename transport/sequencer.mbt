///|
pub struct Sequencer[T] {
  priv clock : Clock
  priv cursor : StepCursor[T]
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Steps[T],
  tempo : Tempo,
  sample_rate~ : SampleRate,
) -> Sequencer[T] {
  let clock = Clock::at_start(tempo, sample_rate)
  { clock, cursor: StepCursor::StepCursor(steps, clock), }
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
pub fn[T] Sequencer::play(self : Sequencer[T], steps : Steps[T]) -> Unit {
  self.cursor.play(steps)
}

///|
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> BlockStatus {
  guard self.clock.running else { return Ready }
  guard self.cursor.is_ready_for_block() else { return OnsetsUnread }
  guard self.clock.begin_block(frames) is Completed else {
    return ClockExhausted
  }
  self.cursor.begin_block()
}

///|
pub fn[T] Sequencer::next_step(self : Sequencer[T]) -> NextStep[T] {
  self.cursor.next_step()
}

///|
pub fn[T] Sequencer::next_onset(self : Sequencer[T]) -> NextOnset[T] {
  self.cursor.next_onset()
}

///|
pub fn[T] Sequencer::current_step(self : Sequencer[T]) -> Int32 {
  self.cursor.current_step()
}

///|
/// Exact fractional progress through the current step, in `[0, 1)`.
pub fn[T] Sequencer::step_phase(self : Sequencer[T]) -> @time.Rational {
  self.cursor.step_phase()
}
