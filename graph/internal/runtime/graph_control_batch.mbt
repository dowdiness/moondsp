///|
/// Fixed-capacity staged (slot, value) pairs.
pub struct ControlBatch {
  priv slots : FixedArray[Int32]
  priv values : FixedArray[Double]
  priv mut count : Int32
  priv mut overflowed : Bool
}

///|
/// An empty batch taking up to `capacity` pairs; `None` for a negative
/// capacity. Zero is an empty batch: an empty update succeeds, any push
/// poisons it.
pub fn ControlBatch::with_capacity(capacity : Int32) -> ControlBatch? {
  guard capacity >= 0 else { return None }
  Some({
    slots: FixedArray::make(capacity, 0),
    values: FixedArray::make(capacity, 0.0),
    count: 0,
    overflowed: false,
  })
}

///|
pub fn ControlBatch::clear(self : ControlBatch) -> Unit {
  self.count = 0
  self.overflowed = false
}

///|
pub fn ControlBatch::length(self : ControlBatch) -> Int32 {
  self.count
}

///|
/// Whether a push found the batch full since the last `clear`.
pub fn ControlBatch::overflowed(self : ControlBatch) -> Bool {
  self.overflowed
}

///|
/// The slot of the `index`-th pair, which is below `length()`.
pub fn ControlBatch::slot(self : ControlBatch, index : Int32) -> Int32 {
  self.slots[index]
}

///|
/// The value of the `index`-th pair, which is below `length()`.
pub fn ControlBatch::value(self : ControlBatch, index : Int32) -> Double {
  self.values[index]
}

///|
/// Stage `value` for `slot`; `false` when the batch is full, which poisons
/// it until `clear`.
pub fn ControlBatch::push(
  self : ControlBatch,
  slot : Int32,
  value : Double,
) -> Bool {
  guard self.count < self.slots.length() else {
    self.overflowed = true
    return false
  }
  self.slots[self.count] = slot
  self.values[self.count] = value
  self.count += 1
  true
}
