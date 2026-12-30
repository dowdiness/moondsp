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
#inline
fn mask_contains(
  builtins : UInt64,
  params_lo : UInt64,
  params_hi : UInt64,
  slot : Int32,
) -> Bool {
  let base = score_controls.length()
  if slot < 0 || slot >= base + @control.MAX_FOLLOW_PARAMS {
    false
  } else if slot < base {
    (builtins & (1UL << slot)) != 0UL
  } else {
    let param_index = slot - base
    let word = if param_index < 64 { params_lo } else { params_hi }
    (word & (1UL << (param_index & 63))) != 0UL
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
  let base = score_controls.length()
  if slot < 0 || slot >= base + @control.MAX_FOLLOW_PARAMS {
    return
  }
  if slot < base {
    self.builtins = self.builtins | (1UL << slot)
  } else {
    let param_index = slot - base
    let bit = 1UL << (param_index & 63)
    if param_index < 64 {
      self.params_lo = self.params_lo | bit
    } else {
      self.params_hi = self.params_hi | bit
    }
  }
}

///|
#inline
fn ControlSet::remove(self : ControlSet, slot : Int32) -> Unit {
  let base = score_controls.length()
  if slot < 0 || slot >= base + @control.MAX_FOLLOW_PARAMS {
    return
  }
  if slot < base {
    self.builtins = self.builtins & (1UL << slot).lnot()
  } else {
    let param_index = slot - base
    let clear_bit = (1UL << (param_index & 63)).lnot()
    if param_index < 64 {
      self.params_lo = self.params_lo & clear_bit
    } else {
      self.params_hi = self.params_hi & clear_bit
    }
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
