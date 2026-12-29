///|
/// Cap on direct-indexed local parameter slots (`0 ..< 1024`, covering up to
/// 512 onset + 512 follow parameters per instrument without allocating a huge
/// table for sparse high IDs up to `MAX_PARAM_INDICES`).
const DIRECT_PARAM_SLOT_CAP : Int32 = 1024

///|
/// Total bits in the inline 2-word (`keys_lo`, `keys_hi`) `Follower` mask.
const FOLLOWER_MASK_BITS : Int32 = 128

///|
/// Maximum continuously-followed instrument parameters representable in the
/// 2-word (128-bit) inline `Follower` mask alongside the built-in controls.
let max_follow_slots : Int32 = FOLLOWER_MASK_BITS - score_controls.length()

///|
/// Immutable per-pool dense control layout mapping both the 23 built-in
/// controls (`0 ..< 23`) and a single instrument's declared parameters into
/// one flat slot space `[0 ..< 23 + P]`:
/// - `0 ..< 23`: built-in controls (`slot == code`)
/// - `23 ..< 23 + follow_count`: `FollowParam`s packed densely first
/// - `23 + follow_count ..< slot_count`: `OnsetParam`s
///
/// Lookup is O(1) for built-ins and dense local slots `< DIRECT_PARAM_SLOT_CAP`,
/// and O(log S) binary search on parallel primitive arrays for sparse IDs up to
/// `MAX_PARAM_INDICES - 1` (zero allocation, zero tuple boxing).
struct ParamSchema {
  instrument : Int32
  follow_count : Int32
  slot_count : Int32
  direct : FixedArray[Int32]
  sparse_local_slots : FixedArray[Int32]
  sparse_slots : FixedArray[Int32]
}

///|
let builtin_schema : ParamSchema = {
  instrument: -1,
  follow_count: 0,
  slot_count: score_controls.length(),
  direct: FixedArray::make(0, -1),
  sparse_local_slots: FixedArray::make(0, -1),
  sparse_slots: FixedArray::make(0, -1),
}

///|
/// A schema covering only the 23 built-in controls, with no instrument-specific
/// parameters.
pub fn ParamSchema::builtins() -> ParamSchema {
  builtin_schema
}

///|
/// Build a dense control layout for one instrument's declared parameters
/// alongside the 23 built-in controls.
pub fn ParamSchema::ParamSchema(
  params : ReadOnlyArray[@control.Control],
) -> ParamSchema {
  let base = score_controls.length()
  let mut instrument = -1
  let follows : Array[Int32] = []
  let onsets : Array[Int32] = []
  for i in 0..<params.length() {
    let code = params[i].encode()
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
      }
    } else if !onsets.contains(local_slot) {
      onsets.push(local_slot)
    }
  }
  let follow_count = follows.length()
  guard follow_count <= max_follow_slots else {
    abort("follow param count exceeds 128-bit follower mask")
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
      // Insertion sort keeps sparse_local_slots ascending for O(log S) binary search.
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
    direct,
    sparse_local_slots,
    sparse_slots,
  }
}

///|
/// Resolve an encoded control key (`Control::encode()`) to its flat slot in
/// `0 ..< slot_count`, or `-1` if absent from this schema or belonging to a
/// different instrument.
fn ParamSchema::slot_of_encoded(self : ParamSchema, code : Int32) -> Int32 {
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
/// Resolve `key` to its dense flat slot index (`0 ..< self.slot_count()`), or
/// `-1` if `key` is not part of this schema.
pub fn ParamSchema::slot_of(
  self : ParamSchema,
  key : @control.Control,
) -> Int32 {
  self.slot_of_encoded(key.encode())
}

///|
/// Returns the dense bit index (`0 ..< 128`) for a followed control, or `-1`
/// if `key` is not followable or not present in this schema's follow range.
fn ParamSchema::follow_bit(self : ParamSchema, key : @control.Control) -> Int32 {
  if !key.follows() {
    return -1
  }
  let slot = self.slot_of(key)
  if slot >= 0 && slot < score_controls.length() + self.follow_count {
    slot
  } else {
    -1
  }
}

///|
/// Total number of slots in this schema (built-in controls plus this
/// instrument's declared parameters).
pub fn ParamSchema::slot_count(self : ParamSchema) -> Int32 {
  self.slot_count
}
