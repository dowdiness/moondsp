///|
/// How many controls a `ControlSet` can have.
const CONTROL_SET_LIMIT : Int32 = 128

///|
/// A set of controls, by their slots in a `Schema`. Its owner makes it once and then changes
/// it, since wasm-gc would allocate each value of two words that is returned.
priv struct ControlSet {
  /// The slots below 64, and those from there on.
  mut low : UInt64
  mut high : UInt64
}

///|
fn ControlSet::ControlSet() -> ControlSet {
  { low: 0UL, high: 0UL, }
}

///|
let no_controls : ControlSet = ControlSet()

///|
fn ControlSet::contains(self : ControlSet, slot : Int32) -> Bool {
  if slot < 0 || slot >= CONTROL_SET_LIMIT {
    false
  } else if slot < 64 {
    (self.low & (1UL << slot)) != 0UL
  } else {
    (self.high & (1UL << (slot - 64))) != 0UL
  }
}

///|
fn ControlSet::is_empty(self : ControlSet) -> Bool {
  (self.low | self.high) == 0UL
}

///|
/// By their slots, which are the same in each `Schema`.
let sound_controls : UInt64 = {
  let mut set = 0UL
  for control in score_controls {
    if control.is_about_sound() {
      set = set | (1UL << control.encode())
    }
  }
  set
}

///|
/// Whether it has a control that an effect after the note does not end.
fn ControlSet::reaches_past_effects(self : ControlSet) -> Bool {
  (self.low & sound_controls.lnot()) != 0UL || self.high != 0UL
}

///|
fn ControlSet::add(self : ControlSet, slot : Int32) -> Unit {
  if slot < 64 {
    self.low = self.low | (1UL << slot)
  } else {
    self.high = self.high | (1UL << (slot - 64))
  }
}

///|
fn ControlSet::remove(self : ControlSet, slot : Int32) -> Unit {
  if slot < 64 {
    self.low = self.low & (1UL << slot).lnot()
  } else {
    self.high = self.high & (1UL << (slot - 64)).lnot()
  }
}

///|
fn ControlSet::clear(self : ControlSet) -> Unit {
  self.low = 0UL
  self.high = 0UL
}

///|
fn ControlSet::copy_from(self : ControlSet, other : ControlSet) -> Unit {
  self.low = other.low
  self.high = other.high
}

///|
/// Make the values in its slots absent, and leave the others.
fn ControlSet::clear_values(
  self : ControlSet,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  let absent = @control.ControlValue::absent()
  for rest = self.low; rest != 0UL; rest = rest & (rest - 1UL) {
    values[rest.ctz()] = absent
  }
  for rest = self.high; rest != 0UL; rest = rest & (rest - 1UL) {
    values[64 + rest.ctz()] = absent
  }
}
