///|
/// How many controls a `ControlSet` can have. In a `Schema` those that every instrument has
/// come first, and there can be 64. The `@control.MAX_FOLLOW_PARAMS` that a note can follow
/// come right after them, so the first word can have some of both.
const CONTROL_SET_LIMIT : Int32 = 192

///|
/// A set of controls, by their slots in a `Schema`. Its owner makes it once and then changes
/// it, since wasm-gc would allocate each value of several words that is returned.
priv struct ControlSet {
  /// The slots below 64, those below 128, and those from there on.
  mut low : UInt64
  mut middle : UInt64
  mut high : UInt64
}

///|
fn ControlSet::ControlSet() -> ControlSet {
  { low: 0UL, middle: 0UL, high: 0UL, }
}

///|
let no_controls : ControlSet = ControlSet()

///|
fn ControlSet::contains(self : ControlSet, slot : Int32) -> Bool {
  if slot < 0 || slot >= CONTROL_SET_LIMIT {
    return false
  }
  let word = if slot < 64 {
    self.low
  } else if slot < 128 {
    self.middle
  } else {
    self.high
  }
  (word & bit_of(slot)) != 0UL
}

///|
fn ControlSet::is_empty(self : ControlSet) -> Bool {
  (self.low | self.middle | self.high) == 0UL
}

///|
/// Of a slot in its word.
fn bit_of(slot : Int32) -> UInt64 {
  1UL << (slot & 63)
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
  ((self.low & sound_controls.lnot()) | self.middle | self.high) != 0UL
}

///|
fn ControlSet::add(self : ControlSet, slot : Int32) -> Unit {
  if slot < 64 {
    self.low = self.low | bit_of(slot)
  } else if slot < 128 {
    self.middle = self.middle | bit_of(slot)
  } else {
    self.high = self.high | bit_of(slot)
  }
}

///|
fn ControlSet::remove(self : ControlSet, slot : Int32) -> Unit {
  if slot < 64 {
    self.low = self.low & bit_of(slot).lnot()
  } else if slot < 128 {
    self.middle = self.middle & bit_of(slot).lnot()
  } else {
    self.high = self.high & bit_of(slot).lnot()
  }
}

///|
fn ControlSet::clear(self : ControlSet) -> Unit {
  self.low = 0UL
  self.middle = 0UL
  self.high = 0UL
}

///|
fn ControlSet::copy_from(self : ControlSet, other : ControlSet) -> Unit {
  self.low = other.low
  self.middle = other.middle
  self.high = other.high
}

///|
/// Make the values in its slots absent, and leave the others.
fn ControlSet::clear_values(
  self : ControlSet,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  clear_word(values, self.low, first=0)
  clear_word(values, self.middle, first=64)
  clear_word(values, self.high, first=128)
}

///|
fn clear_word(
  values : FixedArray[@control.ControlValue],
  word : UInt64,
  first~ : Int32,
) -> Unit {
  let absent = @control.ControlValue::absent()
  for rest = word; rest != 0UL; rest = rest & (rest - 1UL) {
    values[first + rest.ctz()] = absent
  }
}
