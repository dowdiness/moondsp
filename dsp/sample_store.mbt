///|
/// The limit a registration exceeded.
#derive(Eq, Debug)
pub(all) enum SampleLimit {
  /// The sample number is outside the store or unavailable for reservation.
  Entries
  /// The waveform is empty or longer than one waveform may be.
  Length
  /// The store has no free memory left for the waveform.
  Memory
}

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
/// Why `SampleStore::register` registered nothing.
#derive(Eq, Debug)
pub(all) enum SampleRegistrationError {
  /// The registration exceeds a limit of the store.
  Limit(SampleLimit)
  /// A sample is NaN or infinite.
  NotFinite
}

///|
pub impl Show for SampleRegistrationError with fn output(self, logger) {
  logger.write_string(
    match self {
      Limit(Entries) => "exceeds the store's sample numbers"
      Limit(Length) => "exceeds the store's waveform length"
      Limit(Memory) => "exceeds the store's memory"
      NotFinite => "has a non-finite sample"
    },
  )
}

///|
priv struct BlockId(Int32)

///|
/// Publication state of one entry slot in `SampleStore`, kept distinct from a
/// `SamplePlayer`'s playback state so a reservation can never be read as
/// published PCM. Recordings always contain at least one frame; use
/// `SampleStore::clear` to unpublish an entry without allocating memory.
priv enum SlotKind {
  Empty
  /// Contiguous arena space held for an entry's first load until commit.
  Reserved
  /// Committed PCM block readable by players.
  Published
}

///|
/// Start and capacity count scalars. The waveform fields stay fixed from
/// publication until the block is reclaimed in `scan`, when `generation`
/// increments so any missed stale handle fails safe to silence instead of
/// reading a newer tenant's PCM.
priv struct SampleBlock {
  mut generation : Int32
  mut start : Int32
  mut capacity : Int32
  mut frames : FrameCount
  mut layout : PcmLayout
  mut root : @pitch.RootPitch
  mut marked : Bool
}

///|
/// State of the single in-progress write transaction (fieldless enum = unboxed).
priv enum TransactionKind {
  Idle
  /// Writing into a freshly allocated block (freed on `abandon`).
  WritingNew
  /// Writing into an entry's first-load reservation (kept on `abandon`).
  WritingReserved
}

///|
/// Reused across loads. `kind` is the sole state tag.
priv struct SampleTransaction {
  mut kind : TransactionKind
  mut entry : Int32
  mut block : BlockId
  mut next : Int32
  mut until : Int32
}

///|
/// Recorded waveforms by sample number, at the engine's sample rate, as 32-bit
/// floats. Only `make_room` allocates after the store
/// is made: registering copies into its memory, and the renderer only reads it.
///
/// `register` accepts complete non-empty mono or stereo recordings. For chunked
/// loads use `begin`, `append` for each scalar, then `commit`. Use `clear` to
/// unpublish an entry. A voice that started on an entry keeps reading the
/// waveform it started on after the entry is replaced or cleared, because a
/// replacement is written to free memory.
///
/// Liveness is derived directly during `scan` from three root sets:
/// 1. Every `Reserved` and `Published` slot in `self.slots`.
/// 2. Any block owned by an in-progress write transaction.
/// 3. Every active reader marked inside `scan`'s callback.
///
/// **Shared-store ownership**: when two or more players, graphs, or
/// voice pools share a `SampleStore`, the single host that owns the store must
/// call `mark_samples` on **all** of them inside the **same** `scan` call
/// before beginning a registration. Each block also carries a reuse
/// `generation` checked before marking and before reading PCM so a stale handle
/// from an incomplete scan fails safe to silence rather than reading a newer
/// recording; generation checks are defense-in-depth and do not replace a
/// complete scan (a missed reader still loses its tail when its block is
/// reclaimed).
///
/// Only occupied intervals have descriptors. A registration needs both a
/// spare descriptor and a contiguous gap large enough for all its scalars.
struct SampleStore {
  mut memory : FixedArray[Float]
  max_frames : FrameCount
  slot_kind : FixedArray[SlotKind]
  slot_block : FixedArray[BlockId]
  blocks : FixedArray[SampleBlock]
  /// A permutation of all IDs: occupied blocks sorted by start, then spare IDs.
  order : FixedArray[BlockId]
  mut used : Int32
  transaction : SampleTransaction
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
/// A waveform at the rate of the engine. Stereo has left and right in turn.
pub(all) struct Pcm {
  values : FixedArray[Float]
  layout : PcmLayout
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
  let blocks : FixedArray[SampleBlock] = FixedArray::makei(4 * entries + 4, _ => {
    generation: 0,
    start: 0,
    capacity: 0,
    frames: FrameCount(0),
    layout: Mono,
    root: @pitch.RootPitch::assume_valid(0.0),
    marked: false,
  })
  {
    memory: FixedArray::make(capacity, 0.0),
    max_frames,
    slot_kind: FixedArray::make(entries, SlotKind::Empty),
    slot_block: FixedArray::make(entries, BlockId(0)),
    blocks,
    order: FixedArray::makei(blocks.length(), i => BlockId(i)),
    used: 0,
    transaction: { kind: Idle, entry: 0, block: BlockId(0), next: 0, until: 0, },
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
  self.slot_kind.length()
}

///|
pub fn SampleStore::scalar_capacity(self : SampleStore) -> ScalarCount {
  ScalarCount(self.memory.length())
}

///|
/// Whether `entry` has a committed waveform, so a host can report the samples
/// a score plays that are still loading.
pub fn SampleStore::has(self : SampleStore, id~ : Int32) -> Bool {
  id >= 0 && id < self.entries() && self.slot_kind[id] is Published
}

///|
/// Unpublish `id` (or release its reservation), abandoning any pending write
/// targeting `id`. Any sounding player reading the previous waveform keeps it
/// until a `scan` finds no reader holding it. Allocates nothing.
pub fn SampleStore::clear(self : SampleStore, id~ : Int32) -> Unit {
  guard id >= 0 && id < self.entries() else { return }
  if !(self.transaction.kind is Idle) && self.transaction.entry == id {
    self.abandon()
  }
  self.slot_kind[id] = Empty
}

///|
/// Scan for waveforms still referenced by slots, an active write, or active
/// readers marked during `body`, and reclaim every unmarked block.
///
/// When multiple players or graphs share this store, `body` must call
/// `mark_samples` on all of them in the same scan.
pub fn SampleStore::scan(self : SampleStore, body : () -> Unit) -> Unit {
  for i in 0..<self.used {
    self.blocks[self.order[i].0].marked = false
  }
  for i in 0..<self.slot_kind.length() {
    if self.slot_kind[i] is (Reserved | Published) {
      self.blocks[self.slot_block[i].0].marked = true
    }
  }
  if self.transaction.kind is (WritingNew | WritingReserved) {
    self.blocks[self.transaction.block.0].marked = true
  }
  body()
  // Compact only the index. Swapping keeps every released ID in the spare suffix.
  let mut keep = 0
  for i in 0..<self.used {
    let id = self.order[i]
    let block = self.blocks[id.0]
    if !block.marked {
      block.generation += 1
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
  if tx.kind is WritingNew {
    let id = tx.block
    self.blocks[id.0].generation += 1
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
  tx.kind = Idle
}

///|
/// Allocate a descriptor and contiguous arena span of `length` scalars,
/// returning its block index or `-1` when exhausted. Allocates nothing.
fn SampleStore::allocate_block(self : SampleStore, length : Int32) -> Int32 {
  guard self.used < self.order.length() else { return -1 }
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
  guard self.memory.length() - start >= length else { return -1 }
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
  id.0
}

///|
/// Have a free gap for a waveform of `length` values, in larger memory if there is none.
/// Voices read the memory anew in each block, so those that sound go on. Allocates, so not
/// on the audio thread. What no memory can hold gets none, so `register` refuses it.
pub fn SampleStore::make_room(self : SampleStore, length : ScalarCount) -> Unit {
  let end = for at in 0..<self.used; start = 0 {
    let b = self.blocks[self.order[at].0]
    guard b.start - start < length.0 else { return }
    continue b.start + b.capacity
  } nobreak {
    start
  }
  guard self.memory.length() - end < length.0 && length.0 <= 2147483647 - end else {
    return
  }
  let memory = FixedArray::make(end + length.0, 0.0F)
  self.memory.blit_to(memory, len=end)
  self.memory = memory
}

///|
/// Non-empty scalar count for `(layout, frames)`, or `-1` if out of bounds.
fn SampleStore::scalar_length(
  self : SampleStore,
  layout : PcmLayout,
  frames : FrameCount,
) -> Int32 {
  let width = layout.width()
  guard frames.0 > 0 &&
    frames.0 <= self.max_frames.0 &&
    frames.0 <= 2147483647 / width else {
    return -1
  }
  frames.0 * width
}

///|
/// Protect contiguous space for an entry's first load without publishing PCM.
/// The initial waveform may be shorter (e.g. resampling rounds down).
/// Where there is no room for a stereo recording, do not store it in mono instead: what its
/// sides have with opposite signs would be silent.
pub fn SampleStore::reserve(
  self : SampleStore,
  layout~ : PcmLayout,
  frames~ : FrameCount,
  id~ : Int32,
) -> SampleLimit? {
  let tx = self.transaction
  guard id >= 0 &&
    id < self.entries() &&
    self.slot_kind[id] is Empty &&
    (tx.kind is Idle || tx.entry != id) else {
    return Some(Entries)
  }
  let length = self.scalar_length(layout, frames)
  guard length > 0 else { return Some(Length) }
  let index = self.allocate_block(length)
  guard index >= 0 else { return Some(Memory) }
  self.slot_kind[id] = Reserved
  self.slot_block[id] = BlockId(index)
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
  root_pitch~ : @pitch.RootPitch,
) -> SampleLimit? {
  self.abandon()
  guard id >= 0 && id < self.entries() else { return Some(Entries) }
  let length = self.scalar_length(layout, frames)
  guard length > 0 else { return Some(Length) }
  let (kind, block_index) = if self.slot_kind[id] is Reserved {
    let index = self.slot_block[id].0
    guard length <= self.blocks[index].capacity else { return Some(Length) }
    (TransactionKind::WritingReserved, index)
  } else {
    let index = self.allocate_block(length)
    guard index >= 0 else { return Some(Memory) }
    (TransactionKind::WritingNew, index)
  }
  let block = self.blocks[block_index]
  block.frames = frames
  block.layout = layout
  block.root = root_pitch
  let tx = self.transaction
  tx.kind = kind
  tx.entry = id
  tx.block = BlockId(block_index)
  tx.next = block.start
  tx.until = block.start + length
  None
}

///|
/// Append one scalar (L,R for stereo). A refusal cancels the load.
pub fn SampleStore::append(
  self : SampleStore,
  sample : Float,
) -> SampleAppendError? {
  let tx = self.transaction
  guard !(tx.kind is Idle) else { return Some(NoRegistration) }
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
  guard !(tx.kind is Idle) && tx.next == tx.until else { return false }
  // Keep the full reservation across retries, returning its excess only now.
  let block = self.blocks[tx.block.0]
  block.capacity = tx.until - block.start
  self.slot_kind[tx.entry] = Published
  self.slot_block[tx.entry] = tx.block
  tx.kind = Idle
  true
}

///|
/// What keeps the waveform out of any entry, also if there were enough memory.
pub fn SampleStore::check(
  self : SampleStore,
  data : FixedArray[Float],
  layout~ : PcmLayout,
) -> SampleRegistrationError? {
  let width = layout.width()
  guard data.length() % width == 0 &&
    self.scalar_length(layout, FrameCount(data.length() / width)) > 0 else {
    return Some(Limit(Length))
  }
  if data.iter().any(sample => sample.is_nan() || sample.is_inf()) {
    return Some(NotFinite)
  }
  None
}

///|
/// Copy one non-empty waveform atomically. Stereo data must contain complete
/// L/R pairs. A refused registration leaves the registered waveforms unchanged
/// and nothing pending.
pub fn SampleStore::register(
  self : SampleStore,
  id~ : Int32,
  data : FixedArray[Float],
  layout~ : PcmLayout,
  root_pitch~ : @pitch.RootPitch,
) -> SampleRegistrationError? {
  if self.check(data, layout~) is Some(error) {
    self.abandon()
    return Some(error)
  }
  let frames = FrameCount(data.length() / layout.width())
  if self.begin(layout~, frames~, id~, root_pitch~) is Some(limit) {
    return Some(Limit(limit))
  }
  let tx = self.transaction
  data.blit_to(self.memory, len=data.length(), dst_offset=tx.next)
  tx.next = tx.until
  ignore(self.commit())
  None
}
