///|
/// The limit a registration exceeded (ADR-0026 Decision 6).
#derive(Eq, Debug)
pub(all) enum SampleLimit {
  /// The sample number is outside the store or unavailable for reservation.
  Entries
  /// The waveform is longer than one waveform may be.
  Length
  /// The store has no free memory left for the waveform.
  Memory
}

///|
pub extend SampleLimit with Eq::{not_equal, equal}

///|
pub extend SampleLimit with Debug::{to_repr}

///|
/// Why `SampleStore::write` wrote nothing.
#derive(Eq, Debug)
pub(all) enum SampleWriteError {
  /// No registration is pending.
  NoRegistration
  /// The offset is outside the pending waveform.
  Offset
  /// The value is NaN or infinite.
  NotFinite
}

///|
pub extend SampleWriteError with Eq::{not_equal, equal}

///|
pub extend SampleWriteError with Debug::{to_repr}

///|
/// Why `SampleStore::register` registered nothing.
#derive(Eq, Debug)
pub(all) enum SampleRegistrationError {
  /// The registration exceeds a limit of the store.
  Limit(SampleLimit)
  /// A sample is NaN or infinite.
  NotFinite
}

///|
pub extend SampleRegistrationError with Eq::{not_equal, equal}

///|
pub extend SampleRegistrationError with Debug::{to_repr}

///|
/// What a memory block of a `SampleStore` holds.
priv enum SampleBlock {
  /// The slot describes no block.
  Unused
  Free
  /// Owned by an entry until its first successful commit, even across retries.
  Reserved
  /// The waveform of an entry, or one being registered.
  Live
  /// A waveform its entry replaced, kept while players read it.
  Retired
}

///|
/// Recorded waveforms by sample number, at the engine's sample rate, as 32-bit
/// floats (ADR-0026). The store allocates its memory once, when it is made;
/// registering copies into that memory and allocates nothing, and the
/// renderer only reads it.
///
/// A waveform is registered in three steps so a host can copy it in chunks:
/// `begin`, then `write` for each sample, then `commit`. A voice that started
/// on an entry keeps reading the waveform it started on after the entry is
/// replaced, because a replacement is written to free memory.
///
/// A replaced waveform's memory is free again after a scan finds no player
/// reading it (ADR-0026): `begin_scan`, then `mark_samples` on every graph
/// that reads the store, then `end_scan`. A host scans before it begins a
/// registration. A graph it leaves out of the scan may hear another waveform
/// in memory its own was replaced from.
///
/// Memory is a fixed table of blocks: one per waveform, and free blocks that
/// merge with their free neighbours. The table holds every entry's waveform
/// with as many replaced ones again still sounding; a registration that
/// would need more blocks fails with `Memory`.
pub struct SampleStore {
  priv memory : FixedArray[Float]
  priv max_length : Int32
  priv starts : FixedArray[Int32]
  /// The waveform length of each entry, `None` when it has no waveform.
  priv lengths : FixedArray[Int32?]
  priv roots : FixedArray[Double]
  /// The block of each entry's waveform or initial reservation.
  priv blocks : FixedArray[Int32?]
  priv block_kind : FixedArray[SampleBlock]
  priv block_start : FixedArray[Int32]
  priv block_length : FixedArray[Int32]
  /// Whether the scan in progress found a player reading each block.
  priv block_marked : FixedArray[Bool]
  /// The entry being registered.
  priv mut pending_entry : Int32?
  /// The pending registration's block, `None` for an empty waveform.
  priv mut pending_block : Int32?
  priv mut pending_start : Int32
  priv mut pending_length : Int32
  priv mut pending_root : Double
}

///|
const MAX_SAMPLE_STORE_ENTRIES : Int32 = 65536

///|
/// A store of `entries` sample numbers, each waveform at most `max_length`
/// samples long, `capacity` samples in all. Negative sizes count as zero, and
/// `entries` is clamped to 65536 so block table sizing cannot overflow `Int32`.
pub fn SampleStore::SampleStore(
  max_entries~ : Int32,
  max_samples_per_entry~ : Int32,
  total_sample_capacity~ : Int32,
) -> SampleStore {
  let entries = if max_entries <= 0 {
    0
  } else if max_entries > MAX_SAMPLE_STORE_ENTRIES {
    MAX_SAMPLE_STORE_ENTRIES
  } else {
    max_entries
  }
  let capacity = if total_sample_capacity > 0 {
    total_sample_capacity
  } else {
    0
  }
  // Each entry's waveform, as many retired ones, the pending one, and a free
  // block beside each of them.
  let slots = 4 * entries + 4
  let block_kind = FixedArray::make(slots, SampleBlock::Unused)
  let block_length = FixedArray::make(slots, 0)
  if capacity > 0 {
    block_kind[0] = Free
    block_length[0] = capacity
  }
  {
    memory: FixedArray::make(capacity, 0.0),
    max_length: if max_samples_per_entry > 0 {
      max_samples_per_entry
    } else {
      0
    },
    starts: FixedArray::make(entries, 0),
    lengths: FixedArray::make(entries, None),
    roots: FixedArray::make(entries, 0.0),
    blocks: FixedArray::make(entries, None),
    block_kind,
    block_start: FixedArray::make(slots, 0),
    block_length,
    block_marked: FixedArray::make(slots, false),
    pending_entry: None,
    pending_block: None,
    pending_start: 0,
    pending_length: 0,
    pending_root: 0.0,
  }
}

///|
/// The store of a context made without one: it has no entries, so every
/// registration fails and every sample number plays silence.
let empty_sample_store : SampleStore = SampleStore(
  max_entries=0,
  max_samples_per_entry=0,
  total_sample_capacity=0,
)

///|
/// The number of sample numbers.
pub fn SampleStore::entries(self : SampleStore) -> Int32 {
  self.lengths.length()
}

///|
/// The number of samples the store holds in all.
pub fn SampleStore::capacity(self : SampleStore) -> Int32 {
  self.memory.length()
}

///|
/// Whether `entry` has a committed waveform, so a host can report the samples
/// a score plays that are still loading (ADR-0026 Decision 5).
pub fn SampleStore::has(self : SampleStore, id~ : Int32) -> Bool {
  id >= 0 && id < self.lengths.length() && self.lengths[id] is Some(_)
}

///|
/// Start a scan for the waveforms players read: no block is marked.
fn SampleStore::begin_scan(self : SampleStore) -> Unit {
  self.block_marked.fill(false)
}

///|
/// A player reads `block`.
fn SampleStore::mark(self : SampleStore, block : Int32) -> Unit {
  self.block_marked[block] = true
}

///|
/// End a scan: a replaced waveform no player was marked reading is free.

///|
/// Scan for waveforms players are still reading and free any retired
/// waveform not marked during `body`.
pub fn SampleStore::scan(self : SampleStore, body : () -> Unit) -> Unit {
  self.begin_scan()
  defer self.end_scan()
  body()
}

///|
/// End a scan: a replaced waveform no player was marked reading is free.
fn SampleStore::end_scan(self : SampleStore) -> Unit {
  for block in 0..<self.block_kind.length() {
    if self.block_kind[block] is Retired && !self.block_marked[block] {
      self.free_block(block)
    }
  }
}

///|
/// Mark `block` free and merge it with a free block on either side.
fn SampleStore::free_block(self : SampleStore, block : Int32) -> Unit {
  self.block_kind[block] = Free
  let mut block = block
  for other in 0..<self.block_kind.length() {
    if other != block &&
      self.block_kind[other] is Free &&
      self.block_start[other] + self.block_length[other] ==
      self.block_start[block] {
      self.block_length[other] += self.block_length[block]
      self.block_kind[block] = Unused
      block = other
      break
    }
  }
  for other in 0..<self.block_kind.length() {
    if other != block &&
      self.block_kind[other] is Free &&
      self.block_start[block] + self.block_length[block] ==
      self.block_start[other] {
      self.block_length[block] += self.block_length[other]
      self.block_kind[other] = Unused
      break
    }
  }
}

///|
/// Only a dynamic load owns its pending memory. Reservations survive retries.
fn SampleStore::abandon(self : SampleStore) -> Unit {
  if self.pending_entry is Some(_) {
    if self.pending_block is Some(block) && self.block_kind[block] is Live {
      self.free_block(block)
    }
    self.pending_entry = None
    self.pending_block = None
  }
}

///|
fn SampleStore::allocate_block(
  self : SampleStore,
  length : Int32,
  kind : SampleBlock,
) -> Int32? {
  let mut found = None
  for block in 0..<self.block_kind.length() {
    if self.block_kind[block] is Free && self.block_length[block] >= length {
      found = Some(block)
      break
    }
  }
  guard found is Some(found) else { return None }
  let rest = self.block_length[found] - length
  if rest > 0 {
    let mut spare = None
    for slot in 0..<self.block_kind.length() {
      if self.block_kind[slot] is Unused {
        spare = Some(slot)
        break
      }
    }
    guard spare is Some(spare) else { return None }
    self.block_kind[spare] = Free
    self.block_start[spare] = self.block_start[found] + length
    self.block_length[spare] = rest
    self.block_length[found] = length
  }
  self.block_kind[found] = kind
  Some(found)
}

///|
/// Protect contiguous space for an entry's first load without publishing PCM.
/// The initial waveform may be shorter (e.g. resampling rounds down).
pub fn SampleStore::reserve(
  self : SampleStore,
  id~ : Int32,
  length~ : Int32,
) -> SampleLimit? {
  guard id >= 0 &&
    id < self.entries() &&
    self.blocks[id] is None &&
    self.lengths[id] is None &&
    self.pending_entry != Some(id) else {
    return Some(Entries)
  }
  guard length > 0 && length <= self.max_length else { return Some(Length) }
  guard self.allocate_block(length, Reserved) is Some(block) else {
    return Some(Memory)
  }
  self.blocks[id] = Some(block)
  None
}

///|
/// Start a load, abandoning any unfinished write. A replacement always
/// needs its own block so voices may keep reading the previous waveform.
pub fn SampleStore::begin(
  self : SampleStore,
  id~ : Int32,
  length~ : Int32,
  root_pitch~ : Double,
) -> SampleLimit? {
  let entry = id
  if entry < 0 || entry >= self.lengths.length() {
    return Some(Entries)
  }
  if length < 0 || length > self.max_length {
    return Some(Length)
  }
  self.abandon()
  let found = match self.blocks[entry] {
    Some(block) if self.block_kind[block] is Reserved => {
      guard length > 0 && length <= self.block_length[block] else {
        return Some(Length)
      }
      Some(block)
    }
    _ if length == 0 => None
    _ => {
      guard self.allocate_block(length, Live) is Some(block) else {
        return Some(Memory)
      }
      Some(block)
    }
  }
  self.pending_entry = Some(entry)
  self.pending_block = found
  self.pending_start = if found is Some(block) {
    self.block_start[block]
  } else {
    0
  }
  self.pending_length = length
  self.pending_root = root_pitch
  None
}

///|
/// Write sample `offset` of the pending waveform. Returns why it wrote
/// nothing, or `None`. Allocates nothing.
pub fn SampleStore::write(
  self : SampleStore,
  offset~ : Int32,
  sample~ : Float,
) -> SampleWriteError? {
  guard self.pending_entry is Some(_) else { return Some(NoRegistration) }
  guard offset >= 0 && offset < self.pending_length else { return Some(Offset) }
  guard !sample.is_nan() && !sample.is_inf() else { return Some(NotFinite) }
  self.memory[self.pending_start + offset] = sample
  None
}

///|
/// Make the pending waveform the entry's waveform. Returns false when no
/// registration is pending. A waveform it replaces stays readable by the
/// players that read it until a scan finds none does.
pub fn SampleStore::commit(self : SampleStore) -> Bool {
  guard self.pending_entry is Some(entry) else { return false }
  if self.blocks[entry] is Some(replaced) {
    self.block_kind[replaced] = if self.block_kind[replaced] is Reserved {
      Live
    } else {
      Retired
    }
  }
  self.blocks[entry] = self.pending_block
  self.starts[entry] = self.pending_start
  self.lengths[entry] = Some(self.pending_length)
  self.roots[entry] = self.pending_root
  self.pending_entry = None
  self.pending_block = None
  true
}

///|
/// Register `data` for `entry` in one call: `begin`, a `write` per sample,
/// and `commit`. A refused registration leaves the registered waveforms
/// unchanged and nothing pending.
pub fn SampleStore::register(
  self : SampleStore,
  id~ : Int32,
  data : FixedArray[Float],
  root_pitch~ : Double,
) -> SampleRegistrationError? {
  if self.begin(id~, length=data.length(), root_pitch~) is Some(limit) {
    self.abandon()
    return Some(Limit(limit))
  }
  for offset in 0..<data.length() {
    if self.write(offset~, sample=data[offset]) is Some(_) {
      self.abandon()
      return Some(NotFinite)
    }
  }
  ignore(self.commit())
  None
}
