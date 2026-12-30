///|
/// Cap on direct-indexed local parameter slots (`0 ..< 1024`, covering up to
/// 512 onset + 512 follow parameters per instrument without allocating a huge
/// table for sparse high IDs up to `MAX_PARAM_INDICES`).
const DIRECT_PARAM_SLOT_CAP : Int32 = 1024

///|
/// The controls that every instrument has.
let score_controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
/// How many parameters that are followed one instrument can have beside them.
let max_follow_slots : Int32 = CONTROL_SET_LIMIT - score_controls.length()

///|
/// Immutable per-instrument dense control layout mapping the 23 built-in
/// controls (`0 ..< 23`) and one instrument's declared parameters into one flat
/// slot space `[0 ..< 23 + P]`:
/// - `0 ..< 23`: built-in controls (`slot == code`)
/// - `23 ..< 23 + follow_count`: `FollowParam`s packed densely first
/// - `23 + follow_count ..< slot_count`: `OnsetParam`s
struct Schema {
  instrument : Int32
  follow_count : Int32
  slot_count : Int32
  keys : FixedArray[@control.Control]
  direct : FixedArray[Int32]
  sparse_local_slots : FixedArray[Int32]
  sparse_slots : FixedArray[Int32]
}

///|
let builtin_keys : FixedArray[@control.Control] = FixedArray::makei(
  score_controls.length(),
  i => score_controls[i],
)

///|
let builtin_schema : Schema = {
  instrument: -1,
  follow_count: 0,
  slot_count: score_controls.length(),
  keys: builtin_keys,
  direct: FixedArray::make(0, -1),
  sparse_local_slots: FixedArray::make(0, -1),
  sparse_slots: FixedArray::make(0, -1),
}

///|
pub fn Schema::builtins() -> Schema {
  builtin_schema
}

///|
pub impl Default for Schema with fn default() -> Schema {
  builtin_schema
}

///|
/// Build a dense control layout for one instrument's declared parameters
/// alongside the 23 built-in controls.
pub fn Schema::Schema(params : ReadOnlyArray[@control.Control]) -> Schema {
  let base = score_controls.length()
  let mut instrument = -1
  let follows : Array[Int32] = []
  let follow_keys : Array[@control.Control] = []
  let onsets : Array[Int32] = []
  let onset_keys : Array[@control.Control] = []
  for i in 0..<params.length() {
    let key = params[i]
    let code = key.encode()
    let local_slot = @control.Control::encoded_local_slot(code)
    if local_slot < 0 {
      continue
    }
    let inst = @control.Control::encoded_instrument(code)
    if instrument < 0 {
      instrument = inst
    } else {
      guard inst == instrument else { abort("param schema mixes instruments") }
    }
    if (local_slot & 1) != 0 {
      if !follows.contains(local_slot) {
        follows.push(local_slot)
        follow_keys.push(key)
      }
    } else if !onsets.contains(local_slot) {
      onsets.push(local_slot)
      onset_keys.push(key)
    }
  }
  let follow_count = follows.length()
  guard follow_count <= max_follow_slots else {
    abort("an instrument has more parameters to follow than a ControlSet holds")
  }
  let param_count = follow_count + onsets.length()
  if param_count == 0 {
    return builtin_schema
  }
  let mut max_dense = -1
  let mut sparse_count = 0
  for i in 0..<follow_count {
    let local_slot = follows[i]
    if local_slot < DIRECT_PARAM_SLOT_CAP {
      if local_slot > max_dense {
        max_dense = local_slot
      }
    } else {
      sparse_count += 1
    }
  }
  for i in 0..<onsets.length() {
    let local_slot = onsets[i]
    if local_slot < DIRECT_PARAM_SLOT_CAP {
      if local_slot > max_dense {
        max_dense = local_slot
      }
    } else {
      sparse_count += 1
    }
  }
  let direct = if max_dense < 0 {
    FixedArray::make(0, -1)
  } else {
    FixedArray::make(max_dense + 1, -1)
  }
  let sparse_local_slots = FixedArray::make(sparse_count, -1)
  let sparse_slots = FixedArray::make(sparse_count, -1)
  let mut sparse_len = 0
  fn insert_entry(local_slot : Int32, flat_slot : Int32) -> Unit {
    if local_slot < DIRECT_PARAM_SLOT_CAP {
      direct[local_slot] = flat_slot
    } else {
      let mut pos = sparse_len
      while pos > 0 && sparse_local_slots[pos - 1] > local_slot {
        sparse_local_slots[pos] = sparse_local_slots[pos - 1]
        sparse_slots[pos] = sparse_slots[pos - 1]
        pos -= 1
      }
      sparse_local_slots[pos] = local_slot
      sparse_slots[pos] = flat_slot
      sparse_len += 1
    }
  }
  let keys = FixedArray::makei(base + param_count, i => {
    if i < base {
      score_controls[i]
    } else if i < base + follow_count {
      follow_keys[i - base]
    } else {
      onset_keys[i - base - follow_count]
    }
  })
  for i in 0..<follow_count {
    insert_entry(follows[i], base + i)
  }
  for i in 0..<onsets.length() {
    insert_entry(onsets[i], base + follow_count + i)
  }
  {
    instrument,
    follow_count,
    slot_count: base + param_count,
    keys,
    direct,
    sparse_local_slots,
    sparse_slots,
  }
}

///|
fn Schema::slot_of_encoded(self : Schema, code : Int32) -> Int32? {
  let base = score_controls.length()
  if code >= 0 && code < base {
    return Some(code)
  }
  guard self.instrument >= 0 &&
    @control.Control::encoded_instrument(code) == self.instrument else {
    return None
  }
  let local_slot = @control.Control::encoded_local_slot(code)
  guard local_slot >= 0 else { return None }
  if local_slot < self.direct.length() {
    let slot = self.direct[local_slot]
    return if slot >= 0 { Some(slot) } else { None }
  }
  guard local_slot >= DIRECT_PARAM_SLOT_CAP else { return None }
  let mut lo = 0
  let mut hi = self.sparse_local_slots.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    let cur = self.sparse_local_slots[mid]
    if cur == local_slot {
      return Some(self.sparse_slots[mid])
    } else if cur < local_slot {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  None
}

///|
/// The place of `key` among the controls of this instrument, if it is one of them.
#alias("_[_]")
pub fn Schema::slot(self : Schema, key : @control.Control) -> Int32? {
  self.slot_of_encoded(key.encode())
}

///|
/// The same for a control that a sounding note can follow.
fn Schema::followed_slot(self : Schema, key : @control.Control) -> Int32? {
  guard key.follows() &&
    self.slot(key) is Some(slot) &&
    slot < score_controls.length() + self.follow_count else {
    return None
  }
  Some(slot)
}

///|
/// Total number of slots in this schema.
pub fn Schema::length(self : Schema) -> Int32 {
  self.slot_count
}
