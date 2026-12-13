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
  /// The root pitch must be finite, including for an empty recording.
  InvalidRootPitch
}

///|
pub extend SampleLimit with Eq::{not_equal, equal}

///|
pub extend SampleLimit with Debug::{to_repr}

///|
/// Why `SampleStore::append` refused a scalar.
#derive(Eq, Debug)
pub(all) enum SampleAppendError {
  /// No registration is pending.
  NoRegistration
  /// The declared frame count has already been filled.
  Full
  /// The value is NaN or infinite.
  NotFinite
}

///|
pub extend SampleAppendError with Eq::{not_equal, equal}

///|
pub extend SampleAppendError with Debug::{to_repr}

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
priv enum BlockKind {
  /// Owned by an entry until its first successful commit, even across retries.
  Reserved
  Writing
  Live
  /// A waveform its entry replaced, kept while players read it.
  Retired
}

///|
priv struct BlockId(Int32)

///|
/// A bound handle is constructed once per arena block, never per trigger.
/// Silent retains the output layout without pinning any memory.
priv enum SampleBinding {
  Unbound
  Bound(BlockId)
  Silent(PcmLayout)
}

///|
let silent_mono : SampleBinding = Silent(Mono)

///|
let silent_stereo : SampleBinding = Silent(Stereo)

///|
fn silent_binding(layout : PcmLayout) -> SampleBinding {
  match layout {
    Mono => silent_mono
    Stereo => silent_stereo
  }
}

///|
/// Start and capacity count scalars. The waveform fields stay fixed from
/// publication until the last player releases this block, even after retirement.
priv struct SampleBlock {
  binding : SampleBinding
  mut kind : BlockKind
  mut start : Int32
  mut capacity : Int32
  mut frames : FrameCount
  mut layout : PcmLayout
  mut root : Double
  mut marked : Bool
}

///|
/// Recorded waveforms by sample number, at the engine's sample rate, as 32-bit
/// floats (ADR-0026). The store allocates its memory once, when it is made;
/// registering copies into that memory and allocates nothing, and the
/// renderer only reads it.
///
/// `register` accepts complete mono or stereo recordings. For chunked loads
/// use `begin`, `append` for each scalar, then `commit`. A voice that started
/// on an entry keeps reading the waveform it started on after the entry is
/// replaced, because a replacement is written to free memory.
///
/// A replaced waveform's memory is free again after a scan finds no player
/// reading it (ADR-0026): call `mark_samples` on every graph that reads the
/// store inside `scan`. A host scans before it begins a
/// registration. A graph it leaves out of the scan may hear another waveform
/// in memory its own was replaced from.
///
/// Only occupied intervals have descriptors. A registration needs both a
/// spare descriptor and a contiguous gap large enough for all its scalars.
pub struct SampleStore {
  priv memory : FixedArray[Float]
  priv max_frames : FrameCount
  priv slots : FixedArray[SampleBinding]
  priv blocks : FixedArray[SampleBlock]
  /// A permutation of all IDs: occupied blocks sorted by start, then spare IDs.
  priv order : FixedArray[BlockId]
  priv mut used : Int32
  priv transaction : SampleTransaction
}

///|
/// Reused across loads. `entry` is the sole state tag: None is idle, Some
/// is writing. Only a writing transaction owns a block (unless empty).
priv struct SampleTransaction {
  mut entry : Int32?
  mut target : SampleBinding
  mut next : Int32
  mut until : Int32
}

///|
/// Storage layout, independent of the capacity of a graph's output bus.
#derive(Eq, Debug)
pub(all) enum PcmLayout {
  Mono
  Stereo
}

///|
pub fn PcmLayout::width(self : PcmLayout) -> Int32 {
  match self {
    Mono => 1
    Stereo => 2
  }
}

///|
const MAX_SAMPLE_STORE_ENTRIES : Int32 = 65536

///|
pub(all) struct FrameCount(Int32)

///|
pub(all) struct ScalarCount(Int32)

///|
#derive(Debug)
pub(all) suberror StoreConfigError {
  InvalidEntryCount(Int32)
  InvalidFrameLimit(Int32)
  InvalidScalarCapacity(Int32)
}

///|
/// Limits count whole frames per waveform and Float values across the arena.
pub fn SampleStore::SampleStore(
  max_entries~ : Int32,
  max_frames~ : FrameCount,
  capacity~ : ScalarCount,
) -> SampleStore raise StoreConfigError {
  let entries = max_entries
  guard entries >= 0 && entries <= MAX_SAMPLE_STORE_ENTRIES else {
    raise InvalidEntryCount(entries)
  }
  guard max_frames.0 >= 0 else { raise InvalidFrameLimit(max_frames.0) }
  let capacity = capacity.0
  guard capacity >= 0 else { raise InvalidScalarCapacity(capacity) }
  // Allow several sounding generations per entry plus pending transfers.
  let blocks : FixedArray[SampleBlock] = FixedArray::makei(4 * entries + 4, i => {
    binding: Bound(BlockId(i)),
    kind: Writing,
    start: 0,
    capacity: 0,
    frames: FrameCount(0),
    layout: Mono,
    root: 0.0,
    marked: false,
  })
  {
    memory: FixedArray::make(capacity, 0.0),
    max_frames,
    slots: FixedArray::make(entries, Unbound),
    blocks,
    order: FixedArray::makei(blocks.length(), i => BlockId(i)),
    used: 0,
    transaction: { entry: None, target: Unbound, next: 0, until: 0, },
  }
}

///|
/// The store of a context made without one: it has no entries, so every
/// registration fails and every sample number plays silence.
let empty_sample_store : SampleStore = try! SampleStore(
  max_entries=0,
  max_frames=FrameCount(0),
  capacity=ScalarCount(0),
)

///|
/// The number of sample numbers.
pub fn SampleStore::entries(self : SampleStore) -> Int32 {
  self.slots.length()
}

///|
pub fn SampleStore::scalar_capacity(self : SampleStore) -> ScalarCount {
  ScalarCount(self.memory.length())
}

///|
/// Whether `entry` has a committed waveform, so a host can report the samples
/// a score plays that are still loading (ADR-0026 Decision 5).
pub fn SampleStore::has(self : SampleStore, id~ : Int32) -> Bool {
  !(self.published(id) is Unbound)
}

///|
/// A first-load reservation occupies its slot but has no readable PCM yet.
fn SampleStore::published(self : SampleStore, id : Int32) -> SampleBinding {
  guard id >= 0 && id < self.entries() else { return Unbound }
  match self.slots[id] {
    Bound(block) if self.blocks[block.0].kind is Reserved => Unbound
    binding => binding
  }
}

///|
/// Scan for waveforms players are still reading and free any retired
/// waveform not marked during `body`.
pub fn SampleStore::scan(self : SampleStore, body : () -> Unit) -> Unit {
  for i in 0..<self.used {
    self.blocks[self.order[i].0].marked = false
  }
  body()
  // Compact only the index. Swapping keeps every released ID in the spare suffix.
  let mut keep = 0
  for i in 0..<self.used {
    let id = self.order[i]
    let block = self.blocks[id.0]
    if block.kind is Retired && !block.marked {
      continue
    }
    self.order[i] = self.order[keep]
    self.order[keep] = id
    keep += 1
  }
  self.used = keep
}

///|
/// Cancel a pending load without releasing a first-load reservation.
pub fn SampleStore::abandon(self : SampleStore) -> Unit {
  let tx = self.transaction
  guard tx.entry is Some(_) else { return }
  if tx.target is Bound(id) && self.blocks[id.0].kind is Writing {
    let mut at = 0
    while self.order[at].0 != id.0 {
      at += 1
    }
    self.used -= 1
    while at < self.used {
      self.order[at] = self.order[at + 1]
      at += 1
    }
    self.order[at] = id
  }
  tx.entry = None
}

///|
fn SampleStore::allocate_block(
  self : SampleStore,
  length : Int32,
  kind : BlockKind,
) -> SampleBlock? {
  guard self.used < self.order.length() else { return None }
  let mut at = 0
  let mut start = 0
  while at < self.used {
    let b = self.blocks[self.order[at].0]
    if b.start - start >= length {
      break
    }
    start = b.start + b.capacity
    at += 1
  }
  guard self.memory.length() - start >= length else { return None }
  let id = self.order[self.used]
  let mut i = self.used
  while i > at {
    self.order[i] = self.order[i - 1]
    i -= 1
  }
  self.order[at] = id
  self.used += 1
  let found = self.blocks[id.0]
  found.start = start
  found.capacity = length
  found.kind = kind
  Some(found)
}

///|
fn SampleStore::scalar_length(
  self : SampleStore,
  layout : PcmLayout,
  frames : FrameCount,
) -> ScalarCount? {
  let width = layout.width()
  guard frames.0 >= 0 &&
    frames.0 <= self.max_frames.0 &&
    frames.0 <= 2147483647 / width else {
    return None
  }
  Some(ScalarCount(frames.0 * width))
}

///|
/// Protect contiguous space for an entry's first load without publishing PCM.
/// The initial waveform may be shorter (e.g. resampling rounds down).
pub fn SampleStore::reserve(
  self : SampleStore,
  layout~ : PcmLayout,
  frames~ : FrameCount,
  id~ : Int32,
) -> SampleLimit? {
  guard id >= 0 &&
    id < self.entries() &&
    self.slots[id] is Unbound &&
    self.transaction.entry != Some(id) else {
    return Some(Entries)
  }
  guard self.scalar_length(layout, frames) is Some(ScalarCount(length)) &&
    length > 0 else {
    return Some(Length)
  }
  guard self.allocate_block(length, Reserved) is Some(block) else {
    return Some(Memory)
  }
  self.slots[id] = block.binding
  None
}

///|
/// Start a load, abandoning any unfinished write. A replacement always
/// needs its own block so voices may keep reading the previous waveform.
pub fn SampleStore::begin(
  self : SampleStore,
  layout~ : PcmLayout,
  frames~ : FrameCount,
  id~ : Int32,
  root_pitch~ : Double,
) -> SampleLimit? {
  self.abandon()
  guard id >= 0 && id < self.entries() else { return Some(Entries) }
  guard is_finite(root_pitch) else { return Some(InvalidRootPitch) }
  guard self.scalar_length(layout, frames) is Some(ScalarCount(length)) else {
    return Some(Length)
  }
  let tx = self.transaction
  let block = match self.slots[id] {
    Bound(index) if self.blocks[index.0].kind is Reserved => {
      let block = self.blocks[index.0]
      guard length > 0 && length <= block.capacity else { return Some(Length) }
      block
    }
    _ if length == 0 => {
      tx.target = silent_binding(layout)
      tx.next = 0
      tx.until = 0
      tx.entry = Some(id)
      return None
    }
    _ => {
      guard self.allocate_block(length, Writing) is Some(block) else {
        return Some(Memory)
      }
      block
    }
  }
  block.frames = frames
  block.layout = layout
  block.root = root_pitch
  tx.target = block.binding
  tx.next = block.start
  tx.until = block.start + length
  tx.entry = Some(id)
  None
}

///|
/// Append one scalar (L,R for stereo). A refusal cancels the load.
pub fn SampleStore::append(
  self : SampleStore,
  sample : Float,
) -> SampleAppendError? {
  let tx = self.transaction
  guard tx.entry is Some(_) else { return Some(NoRegistration) }
  guard tx.next < tx.until else {
    self.abandon()
    return Some(Full)
  }
  guard !sample.is_nan() && !sample.is_inf() else {
    self.abandon()
    return Some(NotFinite)
  }
  self.memory[tx.next] = sample
  tx.next += 1
  None
}

///|
/// Make the pending waveform the entry's waveform. Returns false when no
/// complete registration is pending. A waveform it replaces stays readable by the
/// players that read it until a scan finds none does.
pub fn SampleStore::commit(self : SampleStore) -> Bool {
  let tx = self.transaction
  guard tx.entry is Some(entry) && tx.next == tx.until else { return false }
  if self.slots[entry] is Bound(old) && self.blocks[old.0].kind is Live {
    self.blocks[old.0].kind = Retired
  }
  if tx.target is Bound(target) {
    // Keep the full reservation across retries, returning its excess only now.
    let block = self.blocks[target.0]
    block.capacity = tx.until - block.start
    block.kind = Live
  }
  self.slots[entry] = tx.target
  tx.entry = None
  true
}

///|
/// Copy one waveform atomically. Stereo data must contain complete L/R pairs.
/// A refused registration leaves the registered waveforms unchanged and nothing pending.
pub fn SampleStore::register(
  self : SampleStore,
  id~ : Int32,
  data : FixedArray[Float],
  layout~ : PcmLayout,
  root_pitch~ : Double,
) -> SampleRegistrationError? {
  let width = layout.width()
  guard data.length() % width == 0 else {
    self.abandon()
    return Some(Limit(Length))
  }
  if self.begin(
      layout~,
      frames=FrameCount(data.length() / width),
      id~,
      root_pitch~,
    )
    is Some(limit) {
    return Some(Limit(limit))
  }
  for sample in data {
    if self.append(sample) is Some(_) {
      return Some(NotFinite)
    }
  }
  ignore(self.commit())
  None
}
