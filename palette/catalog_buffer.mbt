///|
priv enum Batch {
  Idle
  Staging(Int32)
  Rejected
}

///|
pub enum LayoutStatus {
  Accepted
  UnexpectedIndex
  InvalidName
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
  mut published : Int32
  mut batch : Batch
}

///|
/// Local samples are staged after the ones that `catalog` already has.
pub fn CatalogBuffer::CatalogBuffer(
  catalog~ : Catalog = standard_catalog,
) -> CatalogBuffer {
  let { instruments, parts, effects, .. } = catalog
  let entries = catalog.samples.to_owned()
  let base = entries.length()
  for slot in base..<SAMPLE_ENTRIES {
    entries.push(
      recording(
        slot,
        Array(capacity=NAME_LIMIT),
        @pitch.RootPitch::assume_valid(0.0),
        External,
      ),
    )
  }
  let prefixes = FixedArray::makei(SAMPLE_ENTRIES - base + 1, n => Catalog::{
    samples: entries[:base + n],
    instruments,
    parts,
    effects,
  })
  { prefixes, published: 0, batch: Idle, }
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
  name~ : StringView,
  root_midi~ : Double,
) -> LayoutStatus {
  let batch = self.batch
  self.batch = Rejected
  if index != 0 {
    guard batch is Staging(expected) && index == expected else {
      return UnexpectedIndex
    }
  }
  let prefix = self.prefixes[index]
  let slot = prefix.samples.length()
  let codes = name_codes(name)
  if index < self.published {
    let sample = self.prefixes[self.published].samples[slot]
    guard sample.sound.root.midi == root_midi && sample.sound.codes == codes else {
      return PrefixMismatch
    }
  } else {
    guard @pitch.RootPitch::is_valid(root_midi) else { return InvalidPitch }
    guard is_identifier(codes) else { return InvalidName }
    match prefix.check_append(codes) {
      Duplicate => return DuplicateName
      Full => return BankFull
      Available => ()
    }
    let { sound, .. } = self.prefixes[index + 1].samples[slot]
    sound.codes.clear()
    sound.codes.append(codes)
    sound.root = @pitch.RootPitch::assume_valid(root_midi)
  }
  self.batch = Staging(index + 1)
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
