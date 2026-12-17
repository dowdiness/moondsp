///|
pub struct Steps[T] {
  priv authored : FixedArray[T?]
  priv published : FixedArray[T?]
  priv cycles : Int32
  priv steps_per_cycle : Int32
  priv mut dirty_min : Int32
  priv mut dirty_max : Int32
}

///|
/// Spread the table over `cycles` clock cycles, with the same number of
/// evenly spaced steps in each.
pub fn[T] Steps::Steps(
  steps : ArrayView[T?],
  cycles~ : Int32,
) -> Steps[T] raise InvalidStepCount {
  let layout = StepLayout::from_slots(steps.length(), cycles~) catch {
    _ => raise InvalidStepCount
  }
  Steps::from_layout(layout, i => steps[i])
}

///|
/// Initialize one payload per slot of an already validated layout.
pub fn[T] Steps::from_layout(
  layout : StepLayout,
  at : (Int32) -> T?,
) -> Steps[T] {
  let authored = FixedArray::makei(layout.slot_count(), at)
  {
    authored,
    published: authored.copy(),
    cycles: layout.cycles.count(),
    steps_per_cycle: layout.steps_per_cycle,
    dirty_min: 1,
    dirty_max: 0,
  }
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
