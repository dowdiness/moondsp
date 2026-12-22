///|
priv enum Batch {
  Idle
  Staging(Int32)
  Rejected
}

///|
/// Nullary cases keep even refused registrations allocation-free.
pub enum LayoutStatus {
  Accepted
  UnexpectedIndex
  InvalidName
  ReservedName
  InvalidPitch
  DuplicateName
  BankFull
  PrefixMismatch
  BatchRejected
  CountMismatch
}

///|
/// One writer per store. Only unpublished slots are writable. Prefix views
/// share the slots, so retaining a snapshot never exposes a later addition.
struct CatalogBuffer {
  prefixes : FixedArray[Catalog]
  progress : FixedArray[Batch]
  mut published : Int32
  mut batch : Batch
}

///|
pub fn CatalogBuffer::CatalogBuffer(
  catalog~ : Catalog = standard_catalog,
) -> CatalogBuffer {
  let instruments = catalog.instruments
  let entries = standard_catalog.entries.to_owned()
  let base = entries.length()
  for slot in base..<SAMPLE_ENTRIES {
    entries.push(
      Sample::recording(
        slot,
        Array(capacity=NAME_LIMIT),
        @pitch.RootPitch::assume_valid(0.0),
      ),
    )
  }
  let prefixes = FixedArray::makei(SAMPLE_ENTRIES - base + 1, n => Catalog::{
    entries: entries[:base + n],
    instruments,
  })
  // Allocate payload-bearing states once, not per row on the audio thread.
  let progress = FixedArray::makei(SAMPLE_ENTRIES - base, i => Staging(i + 1))
  { prefixes, progress, published: 0, batch: Idle, }
}

///|
pub impl CatalogReader for CatalogBuffer with fn snapshot(self) {
  self.prefixes[self.published]
}

///|
pub extend CatalogBuffer with CatalogReader::{snapshot}

///|
/// Index zero starts a complete list of local entries. Verify the old prefix
/// in place; a rejected row invalidates the entire pending publication.
pub fn CatalogBuffer::stage(
  self : CatalogBuffer,
  index~ : Int32,
  name_codes~ : Array[Int32],
  root_midi~ : Double,
  truncated~ : Bool = false,
) -> LayoutStatus {
  let codes = name_codes
  let midi = root_midi
  let batch = self.batch
  self.batch = Rejected
  guard !truncated else { return InvalidName }
  if index != 0 {
    guard batch is Staging(expected) && index == expected else {
      return UnexpectedIndex
    }
  }
  let prefix = self.prefixes[index]
  let slot = prefix.entries.length()
  if index < self.published {
    let sample = self.prefixes[self.published].entries[slot]
    guard sample.root.midi() == midi && sample.codes == codes else {
      return PrefixMismatch
    }
  } else {
    guard @pitch.RootPitch::is_valid(midi) else { return InvalidPitch }
    match check_name(codes) {
      Invalid => return InvalidName
      Reserved => return ReservedName
      Valid => ()
    }
    match prefix.check_append(codes) {
      Duplicate => return DuplicateName
      Full => return BankFull
      Available => ()
    }
    let sample = self.prefixes[index + 1].entries[slot]
    sample.codes.clear()
    for i in 0..<codes.length() {
      sample.codes.push(codes[i])
    }
    sample.root = @pitch.RootPitch::assume_valid(midi)
  }
  self.batch = self.progress[index]
  Accepted
}

///|
pub fn CatalogBuffer::commit(
  self : CatalogBuffer,
  count~ : Int32,
) -> LayoutStatus {
  let batch = self.batch
  self.batch = Idle
  let staged = match batch {
    Idle => 0
    Staging(n) => n
    Rejected => return BatchRejected
  }
  guard count == staged else { return CountMismatch }
  guard count >= self.published else { return PrefixMismatch }
  self.published = count
  Accepted
}
