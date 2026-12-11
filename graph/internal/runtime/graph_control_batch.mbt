///|
priv enum BatchKind {
  Numeric
  GateOff
  GateOn
}

///|
/// Fixed-capacity staged control writes (numeric parameter or boolean gate).
pub struct ControlBatch {
  priv slots : FixedArray[Int32]
  priv values : FixedArray[Double]
  priv kinds : FixedArray[BatchKind]
  priv mut count : Int32
  priv mut overflowed : Bool
}

///|
/// An empty batch taking up to `capacity` entries; `None` for a negative
/// capacity. Zero is an empty batch: an empty update succeeds, any push
/// poisons it.
pub fn ControlBatch::with_capacity(capacity : Int32) -> ControlBatch? {
  guard capacity >= 0 else { return None }
  Some({
    slots: FixedArray::make(capacity, 0),
    values: FixedArray::make(capacity, 0.0),
    kinds: FixedArray::make(capacity, Numeric),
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
pub fn ControlBatch::capacity(self : ControlBatch) -> Int32 {
  self.slots.length()
}

///|
/// Whether a push found the batch full since the last `clear`.
pub fn ControlBatch::overflowed(self : ControlBatch) -> Bool {
  self.overflowed
}

///|
/// The slot of the `index`-th entry, which is below `length()`.
pub fn ControlBatch::slot(self : ControlBatch, index : Int32) -> Int32 {
  self.slots[index]
}

///|
/// The numeric value of the `index`-th entry, which is below `length()`.
pub fn ControlBatch::value(self : ControlBatch, index : Int32) -> Double {
  self.values[index]
}

///|
/// Whether the `index`-th entry is a gate write.
pub fn ControlBatch::is_gate(self : ControlBatch, index : Int32) -> Bool {
  match self.kinds[index] {
    GateOff | GateOn => true
    Numeric => false
  }
}

///|
/// The boolean value of the `index`-th gate entry (`true` for gate-on).
pub fn ControlBatch::gate_value(self : ControlBatch, index : Int32) -> Bool {
  self.kinds[index] is GateOn
}

///|
/// Stage numeric `value` for `slot`; `false` when the batch is full, which
/// poisons it until `clear`.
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
  self.kinds[self.count] = Numeric
  self.count += 1
  true
}

///|
/// Stage a boolean gate write (`open`) for `slot`; `false` when the batch is
/// full, which poisons it until `clear`.
pub fn ControlBatch::push_gate(
  self : ControlBatch,
  slot : Int32,
  open : Bool,
) -> Bool {
  guard self.count < self.slots.length() else {
    self.overflowed = true
    return false
  }
  self.slots[self.count] = slot
  self.values[self.count] = 0.0
  self.kinds[self.count] = if open { GateOn } else { GateOff }
  self.count += 1
  true
}
