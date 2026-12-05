///|
const MAX_STEPS : Int32 = 65536

///|
#derive(Eq, Debug)
pub(all) suberror BlockRefusal {
  OnsetsUnread
  Time(TimeOutOfRange)
}

///|
pub extend BlockRefusal with Eq::{not_equal, equal}

///|
pub extend BlockRefusal with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub struct Sequencer[T] {
  priv steps : FixedArray[T?]
  priv clock : Clock
  priv mut running : Bool
  priv mut step : Int32
  priv mut next_step_distance : Int64
  priv mut frames : Int32
  priv mut block_distance : Int64
  priv mut sample_distance : Int64
  priv mut offset : Int32
  priv mut read : Bool
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Array[T?],
  tempo : Tempo,
  sample_rate~ : Double,
) -> Sequencer[T] raise SetupError {
  guard steps.length() >= 1 && steps.length() <= MAX_STEPS else {
    raise InvalidStepCount
  }
  {
    steps: FixedArray::from_array(steps),
    clock: Clock::at_start(tempo, sample_rate),
    running: false,
    step: 0,
    next_step_distance: 0L,
    frames: 0,
    block_distance: 0L,
    sample_distance: 1L,
    offset: 0,
    read: true,
  }
}

///|
pub fn[T] Sequencer::start(self : Sequencer[T]) -> Unit {
  self.clock.sample = 0L
  self.clock.ticks = 0L
  self.running = true
  self.step = 0
  self.next_step_distance = 0L
  self.frames = 0
  self.block_distance = 0L
  self.read = true
}

///|
pub fn[T] Sequencer::stop(self : Sequencer[T]) -> Unit {
  self.running = false
  self.frames = 0
}

///|
pub fn[T] Sequencer::set_tempo(self : Sequencer[T], tempo : Tempo) -> Unit {
  self.clock.tempo = tempo
}

///|
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> BlockRefusal? {
  guard self.running else { return None }
  guard self.read else { return Some(OnsetsUnread) }
  let min = -MAX_TIME - 1L
  guard self.next_step_distance >= min + self.block_distance &&
    self.clock.advance(frames.count.reinterpret_as_uint()) is None else {
    self.frames = 0
    return Some(Time(TimeOutOfRange))
  }
  self.read = false
  self.next_step_distance -= self.block_distance
  self.frames = frames.count
  self.sample_distance = self.clock.tempo.milli * self.steps.length().to_int64()
  self.block_distance = frames.count.to_int64() * self.sample_distance
  None
}

///|
pub fn[T] Sequencer::next_onset(self : Sequencer[T]) -> T? {
  let count = self.steps.length()
  while true {
    let offset = if self.next_step_distance <= 0L {
      0L
    } else {
      ceil_div(self.next_step_distance, self.sample_distance)
    }
    guard offset < self.frames.to_int64() else {
      self.read = true
      return None
    }
    let payload = self.steps[self.step]
    self.step = if self.step + 1 == count { 0 } else { self.step + 1 }
    self.next_step_distance += self.clock.scale
    if payload is Some(_) {
      self.offset = offset.to_int()
      return payload
    }
  }
  None
}

///|
pub fn[T] Sequencer::onset_offset(self : Sequencer[T]) -> Int32 {
  self.offset
}
