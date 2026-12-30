///|
/// Maximum built-in controls representable in `ControlSet::builtins`.
const MAX_BUILTIN_CONTROLS : Int32 = 64

///|
/// Built-in controls scoped strictly to a sound before any effect place.
let sound_control_mask : UInt64 = {
  let mut mask = 0UL
  for control in score_controls {
    if control.is_about_sound() {
      mask = mask | (1UL << control.encode())
    }
  }
  mask
}

///|
/// Word and single-bit mask within `ControlSet` / `ControlMask` for a dense
/// schema slot.
#valtype
priv enum SlotTarget {
  Builtin(UInt64)
  ParamLo(UInt64)
  ParamHi(UInt64)
  OutOfRange
}

///|
#inline
fn classify_slot(slot : Int32) -> SlotTarget {
  let base = score_controls.length()
  if slot < 0 || slot >= base + @control.MAX_FOLLOW_PARAMS {
    OutOfRange
  } else if slot < base {
    Builtin(1UL << slot)
  } else {
    let param_index = slot - base
    let bit = 1UL << (param_index & 63)
    if param_index < 64 {
      ParamLo(bit)
    } else {
      ParamHi(bit)
    }
  }
}

///|
#inline
fn mask_contains(
  builtins : UInt64,
  params_lo : UInt64,
  params_hi : UInt64,
  slot : Int32,
) -> Bool {
  match classify_slot(slot) {
    Builtin(bit) => (builtins & bit) != 0UL
    ParamLo(bit) => (params_lo & bit) != 0UL
    ParamHi(bit) => (params_hi & bit) != 0UL
    OutOfRange => false
  }
}

///|
#inline
fn mask_reaches_beyond_sound(
  builtins : UInt64,
  params_lo : UInt64,
  params_hi : UInt64,
) -> Bool {
  (builtins & sound_control_mask.lnot()) != 0UL ||
  (params_lo | params_hi) != 0UL
}

///|
fn clear_word_values(
  values : FixedArray[@control.ControlValue],
  offset : Int32,
  word : UInt64,
) -> Unit {
  let absent = @control.ControlValue::absent()
  for rem = word; rem != 0UL; rem = rem & (rem - 1UL) {
    values[offset + rem.ctz()] = absent
  }
}

///|
/// Reusable set of dense schema slots tracked by a `Follower` or masked
/// `Controls` snapshot. Allocated once with its owner and mutated in place on
/// the audio thread so neither Native nor WasmGC allocates during playback.
///
/// Built-in controls (`0 ..< base`) live in `builtins`; instrument
/// `FollowParam` slots (`base ..< base + @control.MAX_FOLLOW_PARAMS`) live in
/// `params_lo` and `params_hi`.
priv struct ControlSet {
  mut builtins : UInt64
  mut params_lo : UInt64
  mut params_hi : UInt64
}

///|
fn ControlSet::empty() -> ControlSet {
  { builtins: 0UL, params_lo: 0UL, params_hi: 0UL, }
}

///|
let no_follows : ControlSet = ControlSet::empty()

///|
#inline
fn ControlSet::clear(self : ControlSet) -> Unit {
  self.builtins = 0UL
  self.params_lo = 0UL
  self.params_hi = 0UL
}

///|
#inline
fn ControlSet::copy_from(self : ControlSet, source : ControlSet) -> Unit {
  self.builtins = source.builtins
  self.params_lo = source.params_lo
  self.params_hi = source.params_hi
}

///|
#inline
fn ControlSet::is_empty(self : ControlSet) -> Bool {
  (self.builtins | self.params_lo | self.params_hi) == 0UL
}

///|
#inline
fn ControlSet::contains(self : ControlSet, slot : Int32) -> Bool {
  mask_contains(self.builtins, self.params_lo, self.params_hi, slot)
}

///|
#inline
fn ControlSet::add(self : ControlSet, slot : Int32) -> Unit {
  match classify_slot(slot) {
    Builtin(bit) => self.builtins = self.builtins | bit
    ParamLo(bit) => self.params_lo = self.params_lo | bit
    ParamHi(bit) => self.params_hi = self.params_hi | bit
    OutOfRange => ()
  }
}

///|
#inline
fn ControlSet::remove(self : ControlSet, slot : Int32) -> Unit {
  match classify_slot(slot) {
    Builtin(bit) => self.builtins = self.builtins & bit.lnot()
    ParamLo(bit) => self.params_lo = self.params_lo & bit.lnot()
    ParamHi(bit) => self.params_hi = self.params_hi & bit.lnot()
    OutOfRange => ()
  }
}

///|
/// Whether this set includes any control that still applies outside an effect
/// place (non-sound built-in controls or instrument follow parameters).
#inline
fn ControlSet::reaches_beyond_sound(self : ControlSet) -> Bool {
  mask_reaches_beyond_sound(self.builtins, self.params_lo, self.params_hi)
}

///|
/// Clear only the `K` active slots in `values` (`O(K)` via `ctz`).
fn ControlSet::clear_values(
  self : ControlSet,
  values : FixedArray[@control.ControlValue],
) -> Unit {
  let base = score_controls.length()
  clear_word_values(values, 0, self.builtins)
  clear_word_values(values, base, self.params_lo)
  clear_word_values(values, base + 64, self.params_hi)
}

///|
/// Stack-allocated immutable candidate mask used during `plan_follows` so
/// candidate filtering never mutates or allocates on the heap.
#valtype
priv struct ControlMask {
  builtins : UInt64
  params_lo : UInt64
  params_hi : UInt64
}

///|
fn ControlMask::from_keys(
  keys : ReadOnlyArray[@control.Control],
  schema : Schema,
) -> ControlMask {
  let mut builtins = 0UL
  let mut params_lo = 0UL
  let mut params_hi = 0UL
  for key in keys {
    if !key.follows() {
      continue
    }
    match classify_slot(schema.follow_slot(key)) {
      Builtin(bit) => builtins = builtins | bit
      ParamLo(bit) => params_lo = params_lo | bit
      ParamHi(bit) => params_hi = params_hi | bit
      OutOfRange => abort("follow key not in schema or exceeds follower mask")
    }
  }
  { builtins, params_lo, params_hi, }
}

///|
#inline
fn ControlMask::is_empty(self : ControlMask) -> Bool {
  (self.builtins | self.params_lo | self.params_hi) == 0UL
}

///|
#inline
fn ControlMask::contains(self : ControlMask, slot : Int32) -> Bool {
  mask_contains(self.builtins, self.params_lo, self.params_hi, slot)
}

///|
#inline
fn ControlMask::reaches_beyond_sound(self : ControlMask) -> Bool {
  mask_reaches_beyond_sound(self.builtins, self.params_lo, self.params_hi)
}
