///|
/// A score value in MIDI note numbers, in Hz.
pub fn midi_to_hz(value : Double) -> Double {
  440.0 * @math.pow(2.0, (value - 69.0) / 12.0)
}

///|
/// What a control key sets in every graph compiled from one template.
pub(all) enum KeyTarget {
  /// A parameter, taking the key's value through MIDI-to-Hz when
  /// `midi_to_hz`, times `scale`.
  Param(@model.ParamTarget, midi_to_hz~ : Bool, scale~ : Double)
  /// The gate of the envelope at this authoring position.
  Gate(Int32)
}

///|
pub enum KeyControlError {
  BatchCapacityExceeded
  UnknownKey(Int32)
  /// The key, the target and the converted value outside its domain.
  InvalidParamValue(Int32, @model.ParamTarget, Double)
  /// The key, the gate's authoring position and the value.
  InvalidGateValue(Int32, Int32, Double)
}

///|
/// The targets of keys `0..<length()`, resolved once against a template.
pub struct ControlKeys {
  priv targets : FixedArray[FixedArray[KeyTarget]]
}

///|
pub fn ControlKeys::ControlKeys(
  targets : Array[Array[KeyTarget]],
) -> ControlKeys {
  {
    targets: FixedArray::makei(targets.length(), key => {
      FixedArray::from_array(targets[key])
    }),
  }
}

///|
pub fn ControlKeys::length(self : ControlKeys) -> Int32 {
  self.targets.length()
}

///|
fn converted_value(midi : Bool, scale : Double, value : Double) -> Double {
  (if midi { midi_to_hz(value) } else { value }) * scale
}

///|
/// Why `graph` rejects `value` for `key`, or `None`. Allocates nothing when
/// it accepts.
pub fn ControlKeys::check(
  self : ControlKeys,
  graph : CompiledGraph,
  key : Int32,
  value : Double,
) -> KeyControlError? {
  guard key >= 0 && key < self.targets.length() else {
    return Some(UnknownKey(key))
  }
  for target in self.targets[key] {
    match target {
      Param(target, midi_to_hz~, scale~) => {
        let converted = converted_value(midi_to_hz, scale, value)
        guard target.domain.contains(converted, graph.compile_sample_rate) else {
          return Some(InvalidParamValue(key, target, converted))
        }
      }
      Gate(position) =>
        if value != 0.0 && value != 1.0 {
          return Some(InvalidGateValue(key, position, value))
        }
    }
  }
  None
}

///|
/// Write `value` to every target of `key`, which `check` accepted.
pub fn ControlKeys::apply(
  self : ControlKeys,
  graph : CompiledGraph,
  key : Int32,
  value : Double,
) -> Unit {
  for target in self.targets[key] {
    match target {
      Param(target, midi_to_hz~, scale~) =>
        graph.assign(target, converted_value(midi_to_hz, scale, value))
      Gate(position) => graph.gate(position, value == 1.0)
    }
  }
}

///|
/// Check the whole batch, then apply it in order.
pub fn ControlKeys::update(
  self : ControlKeys,
  graph : CompiledGraph,
  batch : GraphControlBatch,
) -> KeyControlError? {
  guard !batch.overflowed else { return Some(BatchCapacityExceeded) }
  for i in 0..<batch.count {
    if self.check(graph, batch.ids[i], batch.values[i]) is Some(error) {
      return Some(error)
    }
  }
  for i in 0..<batch.count {
    self.apply(graph, batch.ids[i], batch.values[i])
  }
  None
}

///|
/// Fixed-capacity staged (key, value) pairs.
pub struct GraphControlBatch {
  priv ids : FixedArray[Int32]
  priv values : FixedArray[Double]
  priv mut count : Int32
  priv mut overflowed : Bool
}

///|
pub fn GraphControlBatch::GraphControlBatch(
  capacity : Int32,
) -> GraphControlBatch {
  // Zero is an empty batch: an empty update succeeds, any push poisons it.
  guard capacity >= 0 else { abort("negative control batch capacity") }
  {
    ids: FixedArray::make(capacity, 0),
    values: FixedArray::make(capacity, 0.0),
    count: 0,
    overflowed: false,
  }
}

///|
pub fn GraphControlBatch::clear(self : GraphControlBatch) -> Unit {
  self.count = 0
  self.overflowed = false
}

///|
pub fn GraphControlBatch::length(self : GraphControlBatch) -> Int32 {
  self.count
}

///|
pub fn GraphControlBatch::push(
  self : GraphControlBatch,
  key : Int32,
  value : Double,
) -> Bool {
  guard self.count < self.ids.length() else {
    self.overflowed = true
    return false
  }
  self.ids[self.count] = key
  self.values[self.count] = value
  self.count += 1
  true
}
