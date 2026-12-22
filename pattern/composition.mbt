///|
/// Documents and MoonBit compositions move events and their control signals
/// through the same time map, including each independently looping entry.
fn[A, O] CompiledPattern::retime(
  self : CompiledPattern[A, O],
  id : @identity.PatternNodeId,
  transform : TimeTransform,
) -> CompiledPattern[A, O] {
  let map = transform.time_map()
  self
  .transform(pat => {
    transform.apply(pat).map_payload_in_place(value => value.prepend(id))
  })
  .map_buses(signal => signal.through(map))
}

///|
/// Each child plays on its own clock inside its slot. Its control buses are
/// silent outside that slot, and the complete sequence is one looping entry.
fn[A, O] CompiledPattern::sequence(
  id : @identity.PatternNodeId,
  key : String,
  children : Array[CompiledPattern[A, O]],
) -> CompiledPattern[A, O] {
  let count = children.length()
  let map = TimeMap::sequence(count)
  let (children, buses) = concat_child_buses(children, (index, signal) => {
    Mapped(map, slot_signals(count, index, signal))
  })
  let pat = sequence(children.map(child => child.pat)).map_payload_in_place(value => {
    value.prepend(id)
  })
  { ..CompiledPattern::single_material(pat, key), buses, }
}

///|
/// Overlay the full queries in order and keep the independent entry clocks.
/// Occurrence numbers disambiguate only identical `(key, period, content)`
/// duplicates so distinct layers sharing a base address stay independent.
#valtype
#derive(Eq, Hash)
priv struct EntryBucket {
  key : String
  period : Period?
  content : String
}

///|
fn[A, O] CompiledPattern::stack(
  children : Array[CompiledPattern[A, O]],
) -> CompiledPattern[A, O] {
  let (children, buses) = concat_child_buses(children, (_, signal) => signal)
  let entries = children
    .iter()
    .flat_map(child => child.entries.iter())
    .collect()
  let counts : Map[EntryBucket, Int32] = Map([])
  let entries = entries.map(entry => {
    let bucket : EntryBucket = {
      key: entry.key,
      period: entry.source.metadata.period,
      content: entry.source.entry_signature(),
    }
    let occurrence = counts.get(bucket).unwrap_or(0)
    counts[bucket] = occurrence + 1
    { ..entry, occurrence, }
  })
  CompiledPattern(stack(children.map(child => child.pat)), entries, buses~)
}

///|
/// Add the provider's buses to the event bindings. An outer bus and each
/// inner bus of the same key combine according to the key's nesting rule.
/// The provider describes the content and period. Events are queried only
/// from the music, preserving each entry's clock and occurrence number.
fn[A, O, B] CompiledPattern::merge_controls(
  self : CompiledPattern[A, O],
  controls : Array[ControlBus],
  provider : Pat[B],
  scope : (PatternNodePath) -> PatternNodePath,
) -> CompiledPattern[A, O] {
  let buses : Array[ControlBus] = []
  let remap : FixedArray[Int32] = FixedArray::make(self.buses.length(), -1)
  for inner, bus in self.buses {
    if !controls.any(control => control.key == bus.key) {
      remap[inner] = buses.length()
      buses.push(bus)
    }
  }
  let provided : Array[(@control.Control, Int32)] = []
  for { key, signal, source, } in controls {
    provided.push((key, buses.length()))
    buses.push({ key, signal, source, })
    for inner, bus in self.buses {
      if bus.key == key {
        remap[inner] = buses.length()
        buses.push({
          key,
          signal: nested_signal(key.nesting(), bus.signal, signal),
          source,
        })
      }
    }
  }
  // Events of one atom share their bindings, so reuse the last result.
  let mut last_in = no_bus_bindings
  let mut last_out = bind_buses(no_bus_bindings, provided, remap)
  let pat = bind_control_kernel(
    self.pat,
    provider.entry_signature(),
    provider.metadata.repeat_period,
    value => {
      if !physical_equal(value.bindings, last_in) {
        last_in = value.bindings
        last_out = bind_buses(value.bindings, provided, remap)
      }
      value.remap(value.value, scope(value.scope), bindings=last_out)
    },
  )
  let entries = pat.entries()
  CompiledPattern(
    pat,
    Array::makei(entries.length(), index => {
      ..self.entries[index],
      source: entries[index],
    }),
    buses~,
  )
}

///|
/// Anonymous expressions have structural roles, never source atoms.
fn[A : WithControls] PatternSnapshot::anonymous(
  root : @identity.PatternNodeId,
  compiled : CompiledPattern[A, Unit],
) -> PatternSnapshot[A, Unit] {
  PatternSnapshot(root, @identity.Revision::zero(), compiled)
}

///|
fn anonymous_node(role : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string(role) catch {
    _ => abort("a built-in pattern role must be a valid node id")
  }
}

///|
let atom_id : @identity.PatternNodeId = anonymous_node("pattern:atom")

///|
let sequence_id : @identity.PatternNodeId = anonymous_node("pattern:sequence")

///|
let stack_id : @identity.PatternNodeId = anonymous_node("pattern:stack")

///|
let reverse_id : @identity.PatternNodeId = anonymous_node("pattern:rev")

///|
let fast_id : @identity.PatternNodeId = anonymous_node("pattern:fast")

///|
let slow_id : @identity.PatternNodeId = anonymous_node("pattern:slow")

///|
/// One whole-cycle event. Supply content only when it identifies the value
/// completely, for comparison across edits.
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::atom(
  value : A,
  content~ : String = "",
) -> PatternSnapshot[A, Unit] {
  let pat = Pat::pure(
    ScopedValue(value, PatternNodePath(atom_id), ()),
    content~,
  )
  PatternSnapshot::anonymous(
    atom_id,
    CompiledPattern::single_material(pat, atom_id.value()),
  )
}

///|
/// A rest occupies a slot in a sequence and contributes no layer to a stack.
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::silence() -> PatternSnapshot[A, Unit] {
  PatternSnapshot::anonymous(atom_id, CompiledPattern(Pat::silence(), []))
}

///|
/// Divide each cycle into equal slots. An empty sequence is silent.
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::sequence(
  parts : Array[PatternSnapshot[A, Unit]],
) -> PatternSnapshot[A, Unit] {
  guard !parts.is_empty() else { return PatternSnapshot::silence() }
  PatternSnapshot::anonymous(
    sequence_id,
    CompiledPattern::sequence(
      sequence_id,
      sequence_id.value(),
      parts.map(part => part.compiled),
    ),
  )
}

///|
/// Play every layer together. Reusing one pattern twice creates independent
/// entries. Regrouping or inserting unrelated layers preserves their addresses.
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::stack(
  parts : Array[PatternSnapshot[A, Unit]],
) -> PatternSnapshot[A, Unit] {
  let parts = parts.filter(part => !part.compiled.entries.is_empty())
  match parts {
    [] => return PatternSnapshot::silence()
    [part] => return part
    _ => ()
  }
  let compiled = CompiledPattern::stack(parts.map(part => part.compiled))
  PatternSnapshot::anonymous(stack_id, compiled)
}

///|
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::retime(
  self : PatternSnapshot[A, Unit],
  change : TimeTransform,
) -> PatternSnapshot[A, Unit] {
  let id = match change {
    Reverse => reverse_id
    Fast(_) => fast_id
    Slow(_) => slow_id
  }
  PatternSnapshot::anonymous(id, self.compiled.retime(id, change))
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidControl {
  InvalidControl(@control.Control, Double)
}

///|
pub impl Show for InvalidControl with fn output(self, logger) {
  let InvalidControl(key, value) = self
  logger.write_string("invalid \{key.name()} value: \{value}")
}

///|
/// A validated `(control, value)` pair that has passed `key.admits(value)`.
pub struct ControlSetting {
  priv key : @control.Control
  priv value : Double
}

///|
/// Validate `value` against `key.admits(value)` once at construction time.
pub fn ControlSetting::ControlSetting(
  key : @control.Control,
  value : Double,
) -> ControlSetting raise InvalidControl {
  guard key.admits(value) else { raise InvalidControl(key, value) }
  { key, value, }
}

///|
pub fn ControlSetting::key(self : ControlSetting) -> @control.Control {
  self.key
}

///|
pub fn ControlSetting::value(self : ControlSetting) -> Double {
  self.value
}

///|
#internal(composition)
pub fn[A : WithControls] PatternSnapshot::with_control_setting(
  self : PatternSnapshot[A, Unit],
  setting : ControlSetting,
) -> PatternSnapshot[A, Unit] {
  let id = anonymous_node("pattern:" + setting.key.name())
  let bus : ControlBus = {
    key: setting.key,
    signal: Const(setting.value),
    source: None,
  }
  let compiled = self.compiled.merge_controls(
    [bus],
    control(setting.key, setting.value),
    path => path.prepend(id),
  )
  PatternSnapshot::anonymous(id, compiled)
}
