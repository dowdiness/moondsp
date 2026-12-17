///|
/// Result of changing a loop during playback. Rejected edits leave it intact.
#derive(Eq, Debug)
pub(all) enum LoopLengthChange {
  Accepted
  TooShort
  TooLong
}

///|
pub extend LoopLengthChange with Eq::{not_equal, equal}

///|
pub extend LoopLengthChange with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// An editable loop. Each track takes its own snapshot at the block boundary.
/// Keep payloads immutable. Replacing a slot is an edit, mutating an object
/// stored in the slot is visible to everyone holding that object.
pub struct Steps[T] {
  priv authored : FixedArray[T?]
  priv mut loop_length : Int32
  priv mut step_rate : StepRate
  priv edits : FixedArray[Int32]
  priv mut next_edit : Int32
  priv mut revision : UInt64
}

///|
/// Play a written pattern at the given rate. Each entry is a hit or a rest.
/// Reserve extra rests to extend the loop during playback.
pub fn[T] Steps::Steps(
  pattern : ArrayView[T?],
  step_rate : StepRate,
  max_steps~ : Int32 = pattern.length(),
) -> Steps[T] raise StepLayoutError {
  let layout = StepLayout(loop_length=pattern.length(), step_rate~)
  Steps::generate(layout, max_steps~, step => {
    if step < pattern.length() {
      pattern[step]
    } else {
      None
    }
  })
}

///|
/// Fit the pattern evenly over the given clock cycles. Seven steps over
/// two cycles put the fourth step across the middle bar line.
pub fn[T] Steps::over(
  pattern : ArrayView[T?],
  cycles~ : Int32,
  max_steps~ : Int32 = pattern.length(),
) -> Steps[T] raise StepLayoutError {
  let length = checked_length(pattern.length().to_int64())
  Steps(pattern, StepRate(steps=length, cycles~), max_steps~)
}

///|
/// Fill all reserved steps in order, including those outside the loop.
/// Validation finishes before calling step_at.
pub fn[T] Steps::generate(
  layout : StepLayout,
  max_steps~ : Int32 = layout.loop_length,
  step_at : (Int32) -> T?,
) -> Steps[T] raise StepLayoutError {
  guard max_steps >= 1 && max_steps <= MAX_STEPS else {
    raise InvalidCapacity(max_steps)
  }
  guard layout.loop_length <= max_steps else {
    raise LoopTooLong(layout.loop_length, max_steps)
  }
  let authored = FixedArray::makei(max_steps, step_at)
  {
    authored,
    loop_length: layout.loop_length,
    step_rate: layout.step_rate,
    edits: FixedArray::make(max_steps, 0),
    next_edit: 0,
    revision: 0UL,
  }
}

///|
/// Largest loop length available without building another table.
pub fn[T] Steps::max_steps(self : Steps[T]) -> Int32 {
  self.authored.length()
}

///|
/// The editable loop length, including rests. Valid indices are 0..<length().
pub fn[T] Steps::length(self : Steps[T]) -> Int32 {
  self.loop_length
}

///|
/// The rate selected for the next block.
pub fn[T] Steps::step_rate(self : Steps[T]) -> StepRate {
  self.step_rate
}

///|
/// Change the editable length immediately and the playing length next block.
/// Shortening a loop hides its tail. Extending it restores the same steps.
pub fn[T] Steps::set_loop_length(
  self : Steps[T],
  length : Int32,
) -> LoopLengthChange {
  guard length > 0 else { return TooShort }
  guard length <= self.max_steps() else { return TooLong }
  self.loop_length = length
  Accepted
}

///|
/// Change this loop's subdivision on the next block, keeping the clock phase.
pub fn[T] Steps::set_step_rate(self : Steps[T], step_rate : StepRate) -> Unit {
  self.step_rate = step_rate
}

///|
#alias("_[_]")
pub fn[T] Steps::at(self : Steps[T], index : Int32) -> T? {
  guard index >= 0 && index < self.length() else { panic() }
  self.authored[index]
}

///|
#alias("_[_]=_")
pub fn[T] Steps::set(self : Steps[T], index : Int32, step : T?) -> Unit {
  guard index >= 0 && index < self.length() else { panic() }
  self.authored[index] = step
  // Remember the last capacity writes, even if a later edit hides the slot.
  self.edits[self.next_edit] = index
  self.next_edit = following_step(self.next_edit, self.max_steps())
  self.revision += 1UL
}

///|
pub fn[T] Steps::iter2(self : Steps[T]) -> Iter2[Int32, T?] {
  self.authored[:self.loop_length].iter2()
}

///|
/// One track's copy of the slots for a particular pattern. The source keeps
/// no references to its readers, so each can advance or disappear independently.
priv struct Clip[T] {
  source : Steps[T]
  slots : FixedArray[T?]
  mut revision : UInt64
}

///|
fn[T] Clip::new(source : Steps[T]) -> Clip[T] {
  { source, slots: source.authored.copy(), revision: source.revision, }
}

///|
/// Copy at most one table's worth of edits. After that many writes any slot
/// may have changed. The revision counts writes modulo 2^64, independently
/// of the ring position so non-power-of-two capacities wrap correctly.
fn[T] Clip::sync(self : Clip[T]) -> Unit {
  let source = self.source
  let writes = source.revision - self.revision
  guard writes != 0UL else { return }
  let capacity = self.slots.length()
  if writes >= capacity.to_uint64() {
    for index in 0..<capacity {
      self.slots[index] = source.authored[index]
    }
  } else {
    let mut position = source.next_edit
    for _ in 0..<writes.to_int() {
      position = if position == 0 { capacity - 1 } else { position - 1 }
      let index = source.edits[position]
      self.slots[index] = source.authored[index]
    }
  }
  self.revision = source.revision
}
