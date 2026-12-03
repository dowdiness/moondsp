///|
/// A voice's frame outside its graph (ADR-0019 Decision 8): its level, its
/// pan, and its send, which voice-frame bindings set. The mix order is
/// gain -> pan -> (dry, send).
pub struct VoiceFrame {
  priv mut gain : Double
  /// WHY the gain pair instead of the pan: a voice mixes every block, and a
  /// pan changes at control rate, so the trig runs once per change.
  priv mut pan_left_gain : Double
  priv mut pan_right_gain : Double
  priv mut send : Double
}

///|
/// A new note's frame: unit gain, centre pan, no send.
fn VoiceFrame::VoiceFrame() -> VoiceFrame {
  {
    gain: 1.0,
    pan_left_gain: @dsp.pan_left_gain(0.0),
    pan_right_gain: @dsp.pan_right_gain(0.0),
    send: 0.0,
  }
}

///|
/// Give the frame a new note's values. Allocates nothing.
fn VoiceFrame::reset(self : VoiceFrame) -> Unit {
  self.gain = 1.0
  self.assign(Pan, 0.0)
  self.send = 0.0
}

///|
/// Set `param` to `value`, which its range holds.
fn VoiceFrame::assign(
  self : VoiceFrame,
  param : VoiceParam,
  value : Double,
) -> Unit {
  match param {
    Gain => self.gain = value
    Pan => {
      self.pan_left_gain = @dsp.pan_left_gain(value)
      self.pan_right_gain = @dsp.pan_right_gain(value)
    }
    Send => self.send = value
  }
}

///|
/// Set `param` to `value`: gain from 0, pan from -1 (left) to 1 (right),
/// send from 0 to 1 (`VoiceParam::admits`). `None` when set, otherwise
/// `InvalidVoiceValue`, changing nothing. Allocates nothing.
pub fn VoiceFrame::set(
  self : VoiceFrame,
  param : VoiceParam,
  value : Double,
) -> GraphControlError? {
  guard param.admits(value) else { return Some(InvalidVoiceValue) }
  self.assign(param, value)
  None
}

///|
/// The voice's level into the left channel: its gain, then the equal-power
/// gain of its pan.
pub fn VoiceFrame::left_gain(self : VoiceFrame) -> Double {
  self.gain * self.pan_left_gain
}

///|
/// The voice's level into the right channel: its gain, then the equal-power
/// gain of its pan.
pub fn VoiceFrame::right_gain(self : VoiceFrame) -> Double {
  self.gain * self.pan_right_gain
}

///|
/// The voice's post-pan gain into its pool's send.
pub fn VoiceFrame::send(self : VoiceFrame) -> Double {
  self.send
}

///|
/// A note's controls on a running graph and on its voice frame: its onset
/// sets the note's values and opens every gate of the graph's template, its
/// release closes them, and a keyed write, addressed by the slots of one
/// template, sets parameters and the frame but never a gate.
pub struct NoteControls[K] {
  priv raw : @runtime.Dsp
  /// The bindings of the template the graph was compiled from.
  priv bindings : ControlBindingMap[K]
  /// The parameter and voice-frame targets of those bindings, addressed by
  /// the slots keyed writes name.
  priv slots : SlotTable[K]
  priv frame : VoiceFrame
  /// Why the last control it refused was refused.
  priv rejection : Rejection[K]
}

///|
/// Note controls on this graph, keyed writes addressed by its template's
/// slots, with a new note's frame. Each call makes new controls with their
/// own frame and rejections. Allocates.
pub fn[K : Eq] Dsp::note_controls(self : Dsp[K]) -> NoteControls[K] {
  let slots = self.bindings.slots.values_by(self.bindings.slots.keys)
  {
    raw: self.raw,
    bindings: self.bindings,
    slots,
    frame: VoiceFrame(),
    rejection: Rejection(slots),
  }
}

///|
/// These controls on the same graph and frame, keyed writes addressed by the
/// slots of `template`: slot `i` sets what this graph's template binds to
/// the key `template` binds at slot `i`, and a key it does not bind reports
/// `UnknownKey`. Their rejections are their own. Allocates.
pub fn[K : Eq] NoteControls::addressed_by(
  self : NoteControls[K],
  template : BoundTemplate[K],
) -> NoteControls[K] {
  let slots = self.bindings.slots.values_by(template.bindings.slots.keys)
  { ..self, slots, rejection: Rejection(slots), }
}

///|
/// Start a note from the values `values` stages by the slots of the graph's
/// template, or change nothing. Each binding whose key has a staged value,
/// the last staged for its slot, takes it in binding order: a parameter
/// through its unit and scale, a voice-frame parameter as it is. A gate takes
/// no value: every gate the template binds opens. The graph's runtime state
/// and the frame start afresh first.
///
/// `None` when the note starts. Otherwise why not, with `last_rejection`
/// naming the first binding, in binding order, that refuses its value.
/// Allocates nothing.
pub fn[K] NoteControls::onset(
  self : NoteControls[K],
  values : ControlBatch[K],
) -> GraphControlError? {
  let slots = self.bindings.slots
  let graph = self.raw.raw_graph()
  guard !values.raw.overflowed() else {
    return Some(self.rejection.overflow(slots))
  }
  for index in 0..<values.raw.length() {
    let slot = values.raw.slot(index)
    if slots.row(slot) is None {
      return Some(
        self.rejection.refuse(slots, slot, -1, values.raw.value(index)),
      )
    }
  }
  let order = self.bindings.order
  for index in 0..<order.length() {
    let binding = order[index]
    let target = self.bindings.target(binding)
    let staged = values.staged(binding.slot)
    guard !(target is Gate(_)) && staged >= 0 else { continue }
    let value = values.raw.value(staged)
    if !target.accepts(graph, value) {
      return Some(
        self.rejection.refuse(slots, binding.slot, binding.target, value),
      )
    }
  }
  self.raw.reset_runtime_state()
  self.frame.reset()
  for index in 0..<order.length() {
    let binding = order[index]
    let target = self.bindings.target(binding)
    let staged = values.staged(binding.slot)
    guard !(target is Gate(_)) && staged >= 0 else { continue }
    self.assign(target, values.raw.value(staged))
  }
  self.set_gates(true)
  None
}

///|
/// Release the note: close every gate the graph's template binds. Allocates
/// nothing.
pub fn[K] NoteControls::release(self : NoteControls[K]) -> Unit {
  self.set_gates(false)
}

///|
fn[K] NoteControls::set_gates(self : NoteControls[K], open : Bool) -> Unit {
  let graph = self.raw.raw_graph()
  let order = self.bindings.order
  for index in 0..<order.length() {
    if self.bindings.target(order[index]) is Gate(gate) {
      graph.gate(gate.position, open)
    }
  }
}

///|
/// Set `target`, which takes `value`, in the graph or the frame.
fn[K] NoteControls::assign(
  self : NoteControls[K],
  target : BoundTarget,
  value : Double,
) -> Unit {
  match target {
    Voice(param) => self.frame.assign(param, value)
    _ => target.apply(self.raw.raw_graph(), value)
  }
}

///|
/// Set every target of `slot`, which the graph took, to `value`.
fn[K] NoteControls::apply(
  self : NoteControls[K],
  slot : ControlSlot,
  value : Double,
) -> Unit {
  guard self.slots.rows[slot.index] is Some(row) else { return }
  for target in 0..<row.length() {
    self.assign(row[target], value)
  }
}

///|
/// Set every parameter and voice-frame target of `slot` to `value`, or none
/// of them when one refuses it; see `Dsp::write`. Allocates nothing.
pub fn[K] NoteControls::write(
  self : NoteControls[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  if self.slots.check(self.raw.raw_graph(), slot, value, self.rejection)
    is Some(error) {
    return Some(error)
  }
  self.apply(slot, value)
  None
}

///|
/// Resolve `key` and `write` it. Allocates nothing.
pub fn[K : Eq] NoteControls::set(
  self : NoteControls[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  let index = self.slots.index_of(key)
  guard index >= 0 else {
    return Some(self.rejection.unbound_key(self.slots, key))
  }
  self.write({ index, }, value)
}

///|
/// What `set_all(batch)` would report, changing nothing. Allocates nothing.
pub fn[K] NoteControls::check_all(
  self : NoteControls[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.slots.check_batch(self.raw.raw_graph(), batch, self.rejection)
}

///|
/// Check the whole batch, then set it in order, or report the first rejected
/// write and change nothing. Allocates nothing.
pub fn[K] NoteControls::set_all(
  self : NoteControls[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  if self.check_all(batch) is Some(error) {
    return Some(error)
  }
  for index in 0..<batch.raw.length() {
    self.apply(batch.slot(index), batch.raw.value(index))
  }
  None
}

///|
/// What the last control these controls refused was; see
/// `Dsp::last_rejection`. Allocates, so read it off the audio thread.
pub fn[K] NoteControls::last_rejection(
  self : NoteControls[K],
) -> GraphRejection[K]? {
  self.rejection.details()
}

///|
/// The voice frame these controls set.
pub fn[K] NoteControls::frame(self : NoteControls[K]) -> VoiceFrame {
  self.frame
}
