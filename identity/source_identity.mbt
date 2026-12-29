///|
/// A validated namespace for one uninterrupted source-tracking lifetime.
#derive(Eq, Hash, Debug)
pub struct SourceEpoch {
  serial : Int64
}

///|
/// A validated source atom identity qualified by its source epoch.
#derive(Eq, Hash, Debug)
pub struct SourceAtomId {
  epoch : SourceEpoch
  serial : Int64
}

///|
/// Which effect it is among all that a text ever has, through its edits. A text that is
/// read anew has others.
#derive(Eq, Debug)
pub(all) struct EffectId {
  /// The call that writes it, as long as nobody touches that.
  call : SourceAtomId
  /// Its number, from 0, among those that the call makes, as a name can be used more than
  /// once.
  nth : Int32
}

///|
/// A validated definition identity qualified by its source epoch.
#derive(Eq, Debug)
pub struct DefinitionId {
  epoch : SourceEpoch
  serial : Int64
}

///|
/// A validated reference identity qualified by its source epoch.
#derive(Eq, Debug)
pub struct ReferenceId {
  epoch : SourceEpoch
  serial : Int64
}

///|
/// A validated reference binding identity qualified by its source epoch.
#derive(Eq, Debug)
pub struct ReferenceBindingId {
  epoch : SourceEpoch
  serial : Int64
}

///|
/// A stable exact identity for one complete quoted notation literal.
#derive(Eq, Debug)
pub struct SourceFrameId {
  epoch : SourceEpoch
  serial : Int64
}

///|
/// JavaScript-safe positive integer upper bound, inclusive.
const SOURCE_IDENTITY_MAX : Int64 = 9007199254740991L

///|
fn validate_source_identity_component(
  value : Int64,
) -> Int64 raise StableIdError {
  guard value > 0L && value <= SOURCE_IDENTITY_MAX else {
    raise StableIdError::InvalidId(value.to_string())
  }
  value
}

///|
/// Construct a validated source epoch.
pub fn SourceEpoch::SourceEpoch(
  value : Int64,
) -> SourceEpoch raise StableIdError {
  { serial: validate_source_identity_component(value), }
}

///|
/// Construct a validated source atom identity.
pub fn SourceAtomId::SourceAtomId(
  epoch : SourceEpoch,
  serial : Int64,
) -> SourceAtomId raise StableIdError {
  { epoch, serial: validate_source_identity_component(serial), }
}

///|
pub fn SourceFrameId::SourceFrameId(
  epoch : SourceEpoch,
  serial : Int64,
) -> SourceFrameId raise StableIdError {
  { epoch, serial: validate_source_identity_component(serial), }
}

///|
/// Construct a validated definition identity.
pub fn DefinitionId::DefinitionId(
  epoch : SourceEpoch,
  serial : Int64,
) -> DefinitionId raise StableIdError {
  { epoch, serial: validate_source_identity_component(serial), }
}

///|
/// Construct a validated reference identity.
pub fn ReferenceId::ReferenceId(
  epoch : SourceEpoch,
  serial : Int64,
) -> ReferenceId raise StableIdError {
  { epoch, serial: validate_source_identity_component(serial), }
}

///|
/// Construct a validated reference binding identity.
pub fn ReferenceBindingId::ReferenceBindingId(
  epoch : SourceEpoch,
  serial : Int64,
) -> ReferenceBindingId raise StableIdError {
  { epoch, serial: validate_source_identity_component(serial), }
}
