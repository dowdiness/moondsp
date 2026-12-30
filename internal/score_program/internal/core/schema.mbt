///|
/// Cap on direct-indexed local parameter slots (`0 ..< 1024`, covering up to
/// 512 onset + 512 follow parameters per instrument without allocating a huge
/// table for sparse high IDs up to `MAX_PARAM_INDICES`).
const DIRECT_PARAM_SLOT_CAP : Int32 = 1024

///|
/// Bit width of the inline built-in control mask (`builtin_keys : UInt64`).
const BUILTIN_MASK_BITS : Int32 = 64

///|
/// Starting bit index of user `FollowParam` slots in the separated 3-word
/// follower mask (`0 ..< 64`: built-in controls; `64 ..< 192`: `FollowParam`s).
const FOLLOW_BIT_BASE : Int32 = BUILTIN_MASK_BITS

///|
/// Maximum continuously-followed instrument parameters representable in the
/// dedicated 2-word (`follow_lo`, `follow_hi`) `FollowParam` mask, independent
/// of the built-in control count.
const MAX_FOLLOW_SLOTS : Int32 = 128

///|
/// Total addressable bit width of the 3-word (`builtin_keys`, `follow_lo`,
/// `follow_hi`) follower mask.
const FOLLOWER_MASK_BITS : Int32 = FOLLOW_BIT_BASE + MAX_FOLLOW_SLOTS

///|
/// Immutable per-instrument dense control layout mapping the built-in controls
/// (`0 ..< B`, where `B = score_controls.length()`) and one instrument's
/// declared parameters into one flat slot space `[0 ..< B + P]`:
/// - `0 ..< B`: built-in controls (`slot == code`)
/// - `B ..< B + follow_count`: `FollowParam`s packed densely first
/// - `B + follow_count ..< slot_count`: `OnsetParam`s
///
/// The follower bitmask separates built-in controls (`0 ..< 64`) from user
/// `FollowParam`s (`64 ..< 192`) via `Schema::bit_of_slot`, keeping `Controls`
/// value arrays densely packed with zero unused holes.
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
/// alongside the built-in controls.
pub fn Schema::Schema(params : ReadOnlyArray[@control.Control]) -> Schema {
  let base = score_controls.length()
  guard base <= BUILTIN_MASK_BITS else {
    abort("built-in control count exceeds 64-bit built-in mask")
  }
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
  guard follow_count <= MAX_FOLLOW_SLOTS else {
    abort("follow param count exceeds 128-bit follow mask")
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
fn Schema::slot_of_encoded(self : Schema, code : Int32) -> Int32 {
  let base = score_controls.length()
  if code >= 0 && code < base {
    return code
  }
  if self.instrument < 0 ||
    @control.Control::encoded_instrument(code) != self.instrument {
    return -1
  }
  let local_slot = @control.Control::encoded_local_slot(code)
  if local_slot < 0 {
    return -1
  }
  if local_slot < self.direct.length() {
    return self.direct[local_slot]
  }
  if local_slot < DIRECT_PARAM_SLOT_CAP {
    return -1
  }
  let mut lo = 0
  let mut hi = self.sparse_local_slots.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    let cur = self.sparse_local_slots[mid]
    if cur == local_slot {
      return self.sparse_slots[mid]
    } else if cur < local_slot {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  -1
}

///|
/// Resolve `key` to its dense slot index (`0 ..< self.length()`), or `-1` if
/// absent from this schema.
#alias("_[_]")
pub fn Schema::slot(self : Schema, key : @control.Control) -> Int32 {
  self.slot_of_encoded(key.encode())
}

///|
/// Map a dense schema slot (`0 ..< self.length()`) to its word-aligned
/// follower mask bit (`0 ..< 64` for built-in controls, `64 ..< 192` for
/// `FollowParam`s), or `-1` for non-followed (`OnsetParam`) or invalid slots.
fn Schema::bit_of_slot(self : Schema, slot : Int32) -> Int32 {
  let base = score_controls.length()
  if slot < 0 {
    -1
  } else if slot < base {
    slot
  } else if slot < base + self.follow_count {
    FOLLOW_BIT_BASE + (slot - base)
  } else {
    -1
  }
}

///|
fn Schema::follow_bit(self : Schema, key : @control.Control) -> Int32 {
  if !key.follows() {
    return -1
  }
  self.bit_of_slot(self.slot(key))
}

///|
/// Total number of slots in this schema.
pub fn Schema::length(self : Schema) -> Int32 {
  self.slot_count
}
