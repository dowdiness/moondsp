///|
/// The most steps one cycle of a `Sequencer` holds. It bounds the onset
/// arithmetic of a block within `Int64`.
const MAX_STEPS : Int32 = 65536

///|
/// A repeating cycle of equal steps on its own clock, each step a payload or
/// a rest. It plays from step 0 when started and finds each block's onsets
/// at the first sample at or after each step, as `Clock::sample_at` does,
/// without allocating.
pub struct Sequencer[T] {
  priv steps : FixedArray[T?]
  priv clock : Clock
  priv mut running : Bool
  /// The cycle index of the next step.
  priv mut step : Int32
  /// The next step's position minus the block's first sample's position,
  /// in ticks times the step count: exact, and independent of tempo.
  priv mut ahead : Int64
  /// The current block's length, 0 when there is no block to play.
  priv mut frames : Int32
  /// `ahead` covered by the current block, at the tempo it plays.
  priv mut covered : Int64
  /// `ahead` covered by one sample of the current block.
  priv mut per_sample : Int64
  priv mut offset : Int32
}

///|
/// A stopped sequencer of `steps`, from 1 through 65536 of them, at `tempo`.
pub fn[T] Sequencer::Sequencer(
  steps : Array[T?],
  tempo : Tempo,
  sample_rate~ : Double,
) -> Sequencer[T] raise TransportError {
  guard steps.length() >= 1 && steps.length() <= MAX_STEPS else {
    raise InvalidStepCount
  }
  {
    steps: FixedArray::from_array(steps),
    clock: Clock::at_start(tempo, sample_rate),
    running: false,
    step: 0,
    ahead: 0L,
    frames: 0,
    covered: 0L,
    per_sample: 1L,
    offset: 0,
  }
}

///|
/// Play from step 0 at the first sample of the next block, running or not.
pub fn[T] Sequencer::start(self : Sequencer[T]) -> Unit {
  self.clock.sample = 0L
  self.clock.ticks = 0L
  self.running = true
  self.step = 0
  self.ahead = 0L
  self.frames = 0
  self.covered = 0L
}

///|
/// Play no further onset, from this block on, until the next start.
pub fn[T] Sequencer::stop(self : Sequencer[T]) -> Unit {
  self.running = false
  self.frames = 0
}

///|
/// Play the blocks that follow at `tempo`, from the current musical position.
pub fn[T] Sequencer::set_tempo(self : Sequencer[T], tempo : Tempo) -> Unit {
  self.clock.tempo = tempo
}

///|
/// Begin the next block of `frames`. A stopped sequencer plays nothing.
/// `TimeOutOfRange` refuses a block past the transport's range; a refused
/// block moves nothing and plays nothing.
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> TransportError? {
  guard self.running else { return None }
  let min = -MAX_TIME - 1L
  guard self.ahead >= min + self.covered &&
    self.clock.advance(frames.count.reinterpret_as_uint()) is None else {
    self.frames = 0
    return Some(TimeOutOfRange)
  }
  self.ahead -= self.covered
  self.frames = frames.count
  self.per_sample = self.clock.tempo.milli * self.steps.length().to_int64()
  self.covered = frames.count.to_int64() * self.per_sample
  None
}

///|
/// The payload of the block's next onset, in step order, or `None` once the
/// block has no more. A step the block's first sample has reached, including
/// one left unread in an earlier block, plays at offset 0.
pub fn[T] Sequencer::next_onset(self : Sequencer[T]) -> T? {
  let count = self.steps.length()
  while true {
    let offset = if self.ahead <= 0L {
      0L
    } else {
      ceil_div(self.ahead, self.per_sample)
    }
    guard offset < self.frames.to_int64() else { return None }
    let payload = self.steps[self.step]
    self.step = if self.step + 1 == count { 0 } else { self.step + 1 }
    self.ahead += self.clock.scale
    if payload is Some(_) {
      self.offset = offset.to_int()
      return payload
    }
  }
  None
}

///|
/// The block-local sample of the onset `next_onset` last returned.
pub fn[T] Sequencer::onset_offset(self : Sequencer[T]) -> Int32 {
  self.offset
}
