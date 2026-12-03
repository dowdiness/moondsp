///|
/// A score value in MIDI note numbers, in Hz.
pub fn midi_to_hz(value : Double) -> Double {
  440.0 * @math.pow(2.0, (value - 69.0) / 12.0)
}

///|
/// What a control slot sets in a compiled graph.
pub(open) trait SlotTarget {
  /// Whether `graph` takes `value` here.
  fn accepts(Self, CompiledGraph, Double) -> Bool
  /// Set `value`, which `accepts` took.
  fn apply(Self, CompiledGraph, Double) -> Unit
}

///|
/// Whether a gate takes `value`: 0 closes it and 1 opens it.
pub fn gate_accepts(value : Double) -> Bool {
  value == 0.0 || value == 1.0
}

///|
/// A target the browser host resolves from its numeric description.
pub(all) enum KeyTarget {
  Param(@model.ParamTarget)
  /// The gate of the envelope at this authoring position.
  Gate(Int32)
}

///|
pub impl SlotTarget for KeyTarget with fn accepts(self, graph, value) {
  match self {
    Param(target) => graph.param_accepts(target, value)
    Gate(_) => gate_accepts(value)
  }
}

///|
pub impl SlotTarget for KeyTarget with fn apply(self, graph, value) {
  match self {
    Param(target) => graph.assign(target, value)
    Gate(position) => graph.gate(position, value == 1.0)
  }
}

///|
/// Why a control changes nothing.
pub enum ControlRejection {
  BatchCapacityExceeded
  /// The slot names no row, or one without targets.
  UnknownSlot(Int32)
  /// The slot, the index in its row of the target that refuses the value,
  /// and the value.
  Rejected(Int32, Int32, Double)
}

///|
/// The targets of each control slot, resolved once against a template; a
/// slot without targets is `None`.
#derive(Debug, Eq)
pub struct ControlTable[T] {
  priv rows : ReadOnlyArray[ReadOnlyArray[T]?]
}

///|
pub fn[T] ControlTable::ControlTable(
  rows : ReadOnlyArray[ReadOnlyArray[T]?],
) -> ControlTable[T] {
  { rows, }
}

///|
pub fn[T] ControlTable::length(self : ControlTable[T]) -> Int32 {
  self.rows.length()
}

///|
/// The targets of `slot`, or `None` when it names no row or one without
/// targets. Allocates nothing.
pub fn[T] ControlTable::row(
  self : ControlTable[T],
  slot : Int32,
) -> ReadOnlyArray[T]? {
  if slot >= 0 && slot < self.rows.length() {
    self.rows[slot]
  } else {
    None
  }
}

///|
/// Why `graph` refuses `value` for `slot`, or `None`. Allocates nothing when
/// it takes it.
pub fn[T : SlotTarget] ControlTable::check(
  self : ControlTable[T],
  graph : CompiledGraph,
  slot : Int32,
  value : Double,
) -> ControlRejection? {
  guard self.row(slot) is Some(row) else { return Some(UnknownSlot(slot)) }
  for index in 0..<row.length() {
    if !row[index].accepts(graph, value) {
      return Some(Rejected(slot, index, value))
    }
  }
  None
}

///|
/// Set `value` on every target of `slot`, which `check` took.
pub fn[T : SlotTarget] ControlTable::apply(
  self : ControlTable[T],
  graph : CompiledGraph,
  slot : Int32,
  value : Double,
) -> Unit {
  guard self.rows[slot] is Some(row) else { return }
  for index in 0..<row.length() {
    row[index].apply(graph, value)
  }
}

///|
/// Check `value` for `slot`, then set it. Allocates nothing when applied.
pub fn[T : SlotTarget] ControlTable::write(
  self : ControlTable[T],
  graph : CompiledGraph,
  slot : Int32,
  value : Double,
) -> ControlRejection? {
  if self.check(graph, slot, value) is Some(rejection) {
    return Some(rejection)
  }
  self.apply(graph, slot, value)
  None
}

///|
/// Why `graph` refuses the batch, or `None`. Allocates nothing when it takes
/// it.
pub fn[T : SlotTarget] ControlTable::check_batch(
  self : ControlTable[T],
  graph : CompiledGraph,
  batch : ControlBatch,
) -> ControlRejection? {
  guard !batch.overflowed else { return Some(BatchCapacityExceeded) }
  for i in 0..<batch.count {
    if self.check(graph, batch.slots[i], batch.values[i]) is Some(rejection) {
      return Some(rejection)
    }
  }
  None
}

///|
/// Set the batch in order, which `check_batch` took.
pub fn[T : SlotTarget] ControlTable::apply_batch(
  self : ControlTable[T],
  graph : CompiledGraph,
  batch : ControlBatch,
) -> Unit {
  for i in 0..<batch.count {
    self.apply(graph, batch.slots[i], batch.values[i])
  }
}

///|
/// Check the whole batch, then set it in order. Allocates nothing when
/// applied.
pub fn[T : SlotTarget] ControlTable::update(
  self : ControlTable[T],
  graph : CompiledGraph,
  batch : ControlBatch,
) -> ControlRejection? {
  if self.check_batch(graph, batch) is Some(rejection) {
    return Some(rejection)
  }
  self.apply_batch(graph, batch)
  None
}

///|
/// Fixed-capacity staged (slot, value) pairs.
pub struct ControlBatch {
  priv slots : FixedArray[Int32]
  priv values : FixedArray[Double]
  priv mut count : Int32
  priv mut overflowed : Bool
}

///|
pub fn ControlBatch::ControlBatch(capacity : Int32) -> ControlBatch {
  // Zero is an empty batch: an empty update succeeds, any push poisons it.
  guard capacity >= 0 else { abort("negative control batch capacity") }
  {
    slots: FixedArray::make(capacity, 0),
    values: FixedArray::make(capacity, 0.0),
    count: 0,
    overflowed: false,
  }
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
