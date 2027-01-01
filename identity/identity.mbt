///|
#derive(Eq, Debug)
pub(all) suberror StableIdError {
  EmptyId
  InvalidId(String)
}

///|
#derive(Eq, Debug)
struct Revision {
  value : Int64
  fingerprint : Int64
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
/// The name that `encode_name` encoded, or `encoded` itself where no name encodes to it.
pub fn decode_name(encoded : String) -> String {
  let name = StringBuilder()
  // Codes stand between two dots, so every second piece is one.
  let mut is_code = false
  for piece in encoded.split(".") {
    if is_code {
      let code = @string.parse_int(piece, radix=16) catch {
        _ => return encoded
      }
      guard code is (0..<=0xFFFF) else { return encoded }
      name.write_char(code.unsafe_to_char())
    } else {
      name.write_view(piece)
    }
    is_code = !is_code
  }
  let name = name.to_string()
  if encode_name(name) == encoded {
    name
  } else {
    encoded
  }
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
#derive(Eq, Hash, Debug)
pub struct PatternNodeId(String)

///|
pub fn PatternNodeId::from_string(
  value : String,
) -> PatternNodeId raise StableIdError {
  PatternNodeId(validate_id_value(value))
}

///|
/// Construct a synthetic node ID for an internal sequential counter.
/// Always valid because `'e'`, `'-'`, and ASCII digits are valid ID characters.
pub fn PatternNodeId::generated(index : Int32) -> PatternNodeId {
  PatternNodeId("e\{index}")
}

///|
/// Disambiguate a validated node ID when the same ID appears in multiple
/// independently parsed trees combined on the host side.
pub fn PatternNodeId::copy(
  self : PatternNodeId,
  index : Int32,
) -> PatternNodeId {
  PatternNodeId("copy:\{index}:\{self.0}")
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
#derive(Eq, Debug)
pub struct OccurrenceId(String)

///|
pub fn OccurrenceId::from_string(
  value : String,
) -> OccurrenceId raise StableIdError {
  OccurrenceId(validate_id_value(value))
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
