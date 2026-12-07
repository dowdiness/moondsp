///|
const MAX_STEPS : Int32 = 65536

///|
#derive(Eq, Debug)
pub(all) suberror BlockRefusal {
  OnsetsUnread
  ClockExhausted
}

///|
pub extend BlockRefusal with Eq::{not_equal, equal}

///|
pub extend BlockRefusal with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidStepCount

///|
pub extend InvalidStepCount with Eq::{not_equal, equal}

///|
pub extend InvalidStepCount with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub struct Steps[T] {
  priv authored : FixedArray[T?]
  priv published : FixedArray[T?]
  priv mut dirty_min : Int32
  priv mut dirty_max : Int32
}

///|
pub fn[T] Steps::Steps(
  steps : ArrayView[T?],
) -> Steps[T] raise InvalidStepCount {
  guard steps.length() >= 1 && steps.length() <= MAX_STEPS else {
    raise InvalidStepCount
  }
  let authored = FixedArray::makei(steps.length(), i => steps[i])
  { authored, published: authored.copy(), dirty_min: 1, dirty_max: 0, }
}

///|
pub fn[T] Steps::length(self : Steps[T]) -> Int32 {
  self.authored.length()
}

///|
#alias("_[_]")
pub fn[T] Steps::at(self : Steps[T], index : Int32) -> T? {
  self.authored[index]
}

///|
#alias("_[_]=_")
pub fn[T] Steps::set(self : Steps[T], index : Int32, step : T?) -> Unit {
  self.authored[index] = step
  if self.dirty_min > self.dirty_max {
    self.dirty_min = index
    self.dirty_max = index
  } else {
    if index < self.dirty_min {
      self.dirty_min = index
    }
    if index > self.dirty_max {
      self.dirty_max = index
    }
  }
}

///|
pub fn[T] Steps::iter2(self : Steps[T]) -> Iter2[Int32, T?] {
  self.authored.iter2()
}

///|
fn[T] Steps::publish(self : Steps[T]) -> FixedArray[T?] {
  if self.dirty_min <= self.dirty_max {
    for i in self.dirty_min..<=self.dirty_max {
      self.published[i] = self.authored[i]
    }
    self.dirty_min = 1
    self.dirty_max = 0
  }
  self.published
}

///|
pub struct Sequencer[T] {
  priv clock : Clock
  priv mut next : Steps[T]
  priv mut playing : FixedArray[T?]
  priv mut running : Bool
  priv mut sample_ticks : Int64
  priv mut step : Int32
  priv mut next_step_distance : Int64
  priv mut frames : Int32
  priv mut sample_distance : Int64
  priv mut offset : Int32
  priv mut last_payload : T?
  priv mut read : Bool
}

///|
pub fn[T] Sequencer::Sequencer(
  steps : Steps[T],
  tempo : Tempo,
  sample_rate~ : SampleRate,
) -> Sequencer[T] {
  {
    clock: Clock::at_start(tempo, sample_rate),
    next: steps,
    playing: steps.published,
    running: false,
    sample_ticks: 1L,
    step: 0,
    next_step_distance: 0L,
    frames: 0,
    sample_distance: 1L,
    offset: 0,
    last_payload: None,
    read: true,
  }
}

///|
pub fn[T] Sequencer::start(self : Sequencer[T]) -> Unit {
  self.clock.reset()
  self.running = true
  self.sample_ticks = 1L
  self.frames = 0
  self.offset = 0
  self.last_payload = None
  self.read = true
}

///|
pub fn[T] Sequencer::stop(self : Sequencer[T]) -> Unit {
  self.running = false
  self.frames = 0
  self.offset = 0
  self.last_payload = None
  self.read = true
}

///|
pub fn[T] Sequencer::set_tempo(self : Sequencer[T], tempo : Tempo) -> Unit {
  self.clock.set_tempo(tempo)
}

///|
pub fn[T] Sequencer::play(self : Sequencer[T], steps : Steps[T]) -> Unit {
  self.next = steps
}

///|
fn floor_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator < 0L {
    quotient - 1L
  } else {
    quotient
  }
}

///|
pub fn[T] Sequencer::begin_block(
  self : Sequencer[T],
  frames : BlockFrames,
) -> BlockRefusal? {
  guard self.running else { return None }
  guard self.read else { return Some(OnsetsUnread) }
  let start = self.clock.ticks
  guard self.clock.advance(frames.count.reinterpret_as_uint()) is None else {
    return Some(ClockExhausted)
  }
  self.playing = self.next.publish()
  let count = self.playing.length().to_int64()
  let scale = self.clock.scale
  let milli = self.clock.tempo.milli
  let played = start - self.sample_ticks
  let cycles = floor_div(played, scale)
  let next = (played - cycles * scale) * count / scale + 1L
  self.step = if next == count { 0 } else { next.to_int() }
  self.next_step_distance = next * scale - (start - cycles * scale) * count
  self.sample_distance = milli * count
  self.frames = frames.count
  self.sample_ticks = milli
  self.read = false
  None
}

///|
pub fn[T] Sequencer::next_step(self : Sequencer[T]) -> Int32? {
  guard !self.read else { return None }
  let count = self.playing.length()
  let offset = if self.next_step_distance <= 0L {
    0L
  } else {
    ceil_div(self.next_step_distance, self.sample_distance)
  }
  guard offset < self.frames.to_int64() else {
    self.read = true
    return None
  }
  let index = self.step
  self.last_payload = self.playing[index]
  self.offset = offset.to_int()
  self.step = if index + 1 == count { 0 } else { index + 1 }
  self.next_step_distance += self.clock.scale
  Some(index)
}

///|
pub fn[T] Sequencer::step_offset(self : Sequencer[T]) -> Int32 {
  self.offset
}

///|
pub fn[T] Sequencer::step_payload(self : Sequencer[T]) -> T? {
  self.last_payload
}

///|
pub fn[T] Sequencer::next_onset(self : Sequencer[T]) -> T? {
  while self.next_step() is Some(_) {
    if self.last_payload is Some(_) {
      return self.last_payload
    }
  }
  None
}

///|
pub fn[T] Sequencer::onset_offset(self : Sequencer[T]) -> Int32 {
  self.offset
}

///|
fn[T] Sequencer::step_ticks(self : Sequencer[T]) -> Int64 {
  let count = self.playing.length().to_int64()
  self.clock.ticks % self.clock.scale * count
}

///|
pub fn[T] Sequencer::current_step(self : Sequencer[T]) -> Int32 {
  (self.step_ticks() / self.clock.scale).to_int()
}

///|
pub fn[T] Sequencer::step_phase_num(self : Sequencer[T]) -> Int64 {
  let scale = self.clock.scale
  let remainder = self.step_ticks() % scale
  remainder / gcd(remainder, scale)
}

///|
pub fn[T] Sequencer::step_phase_den(self : Sequencer[T]) -> Int64 {
  let scale = self.clock.scale
  let remainder = self.step_ticks() % scale
  scale / gcd(remainder, scale)
}

///|
pub fn[T] Sequencer::step_phase(self : Sequencer[T]) -> Double {
  let scale = self.clock.scale
  (self.step_ticks() % scale).to_double() / scale.to_double()
}
