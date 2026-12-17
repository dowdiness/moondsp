///|
#derive(Eq, Debug)
pub(all) suberror StableIdError {
  EmptyId
  InvalidId(String)
}

///|
#derive(Eq, Debug)
pub struct Revision {
  priv value : Int64
  priv fingerprint : Int64
}

///|
pub fn Revision::zero() -> Revision {
  { value: 0L, fingerprint: 0L, }
}

///|
pub fn Revision::next(self : Revision) -> Revision {
  let modulus = 2147483629L
  let multiplier = 131071L
  {
    value: self.value + 1L,
    fingerprint: (self.fingerprint % modulus * multiplier + 1L) % modulus,
  }
}

///|
pub fn Revision::max(self : Revision, other : Revision) -> Revision {
  if self.value > other.value {
    self
  } else if self.value < other.value {
    other
  } else if self.fingerprint >= other.fingerprint {
    self
  } else {
    other
  }
}

///|
pub fn Revision::combine(self : Revision, other : Revision) -> Revision {
  let modulus = 2147483647L
  let multiplier = 65537L
  let fingerprint_modulus = 2147483629L
  let fingerprint_multiplier = 131071L
  {
    value: (self.value % modulus * multiplier + other.value % modulus) % modulus,
    fingerprint: (
      self.fingerprint % fingerprint_modulus * fingerprint_multiplier +
      other.fingerprint % fingerprint_modulus +
      1L
    ) %
    fingerprint_modulus,
  }
}

///|
pub fn Revision::value(self : Revision) -> Int64 {
  self.value
}

///|
fn valid_id_code(code : Int32) -> Bool {
  (code >= 'a'.to_int() && code <= 'z'.to_int()) ||
  (code >= 'A'.to_int() && code <= 'Z'.to_int()) ||
  (code >= '0'.to_int() && code <= '9'.to_int()) ||
  code == '_'.to_int() ||
  code == '-'.to_int() ||
  code == '.'.to_int() ||
  code == ':'.to_int()
}

///|
/// Encode a name as part of a stable id. Escape the delimiter too, so
/// literal ".e9." and "é" remain distinct. Encoding uses UTF-16 code units.
pub fn encode_name(name : String) -> String {
  let encoded = StringBuilder()
  for index in 0..<name.length() {
    let code = name[index].to_int()
    if code.to_char() is Some(ch) && valid_id_code(code) && ch != '.' {
      encoded.write_char(ch)
    } else {
      encoded <+ ".\{code.to_string(radix=16)}."
    }
  }
  encoded.to_string()
}

///|
fn validate_id_value(value : String) -> String raise StableIdError {
  guard !value.is_empty() else { raise EmptyId }
  for index in 0..<value.length() {
    guard valid_id_code(value[index].to_int()) else { raise InvalidId(value) }
  }
  value
}

///|
#derive(Eq, Debug)
pub struct PatternNodeId(String)

///|
pub fn PatternNodeId::from_string(
  value : String,
) -> PatternNodeId raise StableIdError {
  PatternNodeId(validate_id_value(value))
}

///|
pub fn PatternNodeId::value(self : PatternNodeId) -> String {
  self.0
}

///|
#derive(Eq, Debug)
pub struct SectionId(String)

///|
pub fn SectionId::from_string(value : String) -> SectionId raise StableIdError {
  SectionId(validate_id_value(value))
}

///|
/// A section is identified by its full, nonempty name in either notation.
pub fn SectionId::from_name(name : String) -> SectionId raise StableIdError {
  guard !name.is_empty() else { raise EmptyId }
  SectionId("section:" + encode_name(name))
}

///|
pub fn SectionId::value(self : SectionId) -> String {
  self.0
}

///|
#derive(Eq, Debug)
pub struct SectionLayerId(String)

///|
/// The implicit layer of a section written as one expression.
pub fn SectionLayerId::main() -> SectionLayerId {
  SectionLayerId("main")
}

///|
pub fn SectionLayerId::from_string(
  value : String,
) -> SectionLayerId raise StableIdError {
  SectionLayerId(validate_id_value(value))
}

///|
pub fn SectionLayerId::value(self : SectionLayerId) -> String {
  self.0
}

///|
#derive(Eq, Debug)
pub struct OccurrenceId(String)

///|
pub fn OccurrenceId::from_string(
  value : String,
) -> OccurrenceId raise StableIdError {
  OccurrenceId(validate_id_value(value))
}

///|
pub fn OccurrenceId::value(self : OccurrenceId) -> String {
  self.0
}

///|
#derive(Eq, Debug)
pub struct PatchNodeId(String)

///|
pub fn PatchNodeId::from_string(
  value : String,
) -> PatchNodeId raise StableIdError {
  PatchNodeId(validate_id_value(value))
}

///|
pub fn PatchNodeId::value(self : PatchNodeId) -> String {
  self.0
}

///|
pub extend StableIdError with Eq::{equal, not_equal}

///|
pub extend StableIdError with Debug::{to_repr}

///|
pub extend Revision with Eq::{equal, not_equal}

///|
pub extend Revision with Debug::{to_repr}

///|
pub extend PatternNodeId with Eq::{equal, not_equal}

///|
pub extend PatternNodeId with Debug::{to_repr}

///|
pub extend SectionId with Eq::{equal, not_equal}

///|
pub extend SectionId with Debug::{to_repr}

///|
pub extend SectionLayerId with Eq::{equal, not_equal}

///|
pub extend SectionLayerId with Debug::{to_repr}

///|
pub extend OccurrenceId with Eq::{equal, not_equal}

///|
pub extend OccurrenceId with Debug::{to_repr}

///|
pub extend PatchNodeId with Eq::{equal, not_equal}

///|
pub extend PatchNodeId with Debug::{to_repr}
