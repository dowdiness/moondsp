///|
pub const SAMPLE_ENTRIES : Int32 = 64

///|
#derive(Eq, Debug)
pub struct SampleName(String)

///|
const NAME_LIMIT = 64

///|
fn matches(codes : Array[Int32], text : String) -> Bool {
  guard codes.length() == text.length() else { return false }
  for i in 0..<codes.length() {
    if codes[i] != text[i].to_int() {
      return false
    }
  }
  true
}

///|
let reserved_names : Array[String] = Drum::all().map(d => d.name()) +
  Instrument::all().map(i => i.name())

///|
priv enum NameStatus {
  Valid
  Invalid
  Reserved
}

///|
fn check_name(codes : Array[Int32]) -> NameStatus {
  guard codes.length() > 0 && codes.length() <= NAME_LIMIT else {
    return Invalid
  }
  for i in 0..<codes.length() {
    let code = codes[i]
    guard code is (0..<=127) else { return Invalid }
    let c = code.unsafe_to_char()
    guard c is ('A'..<='Z' | 'a'..<='z' | '_') || (i > 0 && c is ('0'..<='9')) else {
      return Invalid
    }
  }
  for i in 0..<reserved_names.length() {
    if matches(codes, reserved_names[i]) {
      return Reserved
    }
  }
  Valid
}

///|
fn name_codes(name : String) -> Array[Int32] {
  Array::makei(name.length(), i => name[i].to_int())
}

///|
pub fn SampleName::parse(name : String) -> Result[SampleName, String] {
  let status = if name.length() > NAME_LIMIT {
    Invalid
  } else {
    check_name(name_codes(name))
  }
  match status {
    Invalid =>
      Err(
        "invalid sample name '\{name}': expected a Mini identifier of at most 64 characters",
      )
    Reserved => Err("duplicate or reserved sample name '\{name}'")
    Valid => Ok(SampleName(name))
  }
}

///|
#derive(Eq, Debug)
pub struct RootPitch(Double)

///|
fn valid_pitch(midi : Double) -> Bool {
  midi >= 0.0 && midi <= 127.0
}

///|
pub fn RootPitch::from_midi(midi : Double) -> RootPitch? {
  if valid_pitch(midi) {
    Some(RootPitch(midi))
  } else {
    None
  }
}

///|
/// Only a catalog issues a resolved sample. Its slot belongs to that layout.
#derive(Eq, Debug)
struct Sample {
  codes : Array[Int32]
  mut root : RootPitch
  slot : Int32
  description : String?
  source : SampleSource
}

///|
fn Sample::recording(
  slot : Int32,
  codes : Array[Int32],
  root : RootPitch,
) -> Sample {
  { codes, root, slot, source: Recorded, description: None, }
}

///|
pub extend Sample with Eq::{not_equal, equal}

///|
pub extend Sample with Debug::{to_repr}

///|
pub fn Sample::name(self : Sample) -> String {
  let text = StringBuilder()
  for code in self.codes {
    text.write_char(code.unsafe_to_char())
  }
  text.to_string()
}

///|
pub fn Sample::root_pitch(self : Sample) -> Double {
  self.root.0
}

///|
pub fn Sample::number(self : Sample) -> Int32 {
  self.slot
}

///|
pub fn Sample::description(self : Sample) -> String {
  match self.description {
    None => "local recording, MIDI \{self.root.0}"
    Some(text) => text
  }
}

///|
pub fn Sample::source(self : Sample) -> SampleSource {
  self.source
}

///|
/// A snapshot sees only the immutable prefix published to it.
struct Catalog {
  entries : ArrayView[Sample]
}

///|
/// Only a fixed catalog or its append-only publisher can supply a reader.
pub trait CatalogReader {
  fn snapshot(Self) -> Catalog
}

///|
pub impl CatalogReader for Catalog with fn snapshot(self) {
  self
}

///|
pub fn Catalog::empty() -> Catalog {
  { entries: [][:], }
}

///|
let standard_catalog : Catalog = {
  let entries : Array[Sample] = []
  fn add(
    name : String,
    midi : Double,
    description : String,
    source : SampleSource,
  ) -> Unit {
    entries.push({
      codes: name_codes(SampleName::parse(name).unwrap().0),
      root: RootPitch::from_midi(midi).unwrap(),
      slot: entries.length(),
      description: Some(description),
      source,
    })
  }
  add("ping", 69, "decaying sine ping", Generated)
  add("burst", 60, "short noise burst", Generated)
  add("piano_c2", 36, "grand piano, C2", Recorded)
  add("piano_c4", 60, "grand piano, C4", Recorded)
  add("piano_c6", 84, "grand piano, C6", Recorded)
  add("upright_a4", 69, "upright piano, A4", Recorded)
  add("mbira_e3", 52, "mbira, E3", Recorded)
  add("mbira_b4", 71, "mbira, B4", Recorded)
  add("mbira_fs5", 78, "mbira, F#5", Recorded)
  add("kalimba_cs5", 73, "kalimba, C#5", Recorded)
  add("kalimba_g5", 79, "kalimba, G5", Recorded)
  { entries: entries[:], }
}

///|
pub fn Catalog::standard() -> Catalog {
  standard_catalog
}

///|
pub fn Catalog::samples(self : Catalog) -> ArrayView[Sample] {
  self.entries
}

///|
pub fn Catalog::at(self : Catalog, slot : Int32) -> Sample? {
  self.entries.get(slot)
}

///|
pub fn Catalog::resolve(self : Catalog, name : String) -> Sample? {
  for sample in self.entries {
    if matches(sample.codes, name) {
      return Some(sample)
    }
  }
  None
}

///|
priv enum AppendStatus {
  Available
  Duplicate
  Full
}

///|
/// Factory names are reserved even in catalogs built from empty().
fn Catalog::check_append(self : Catalog, codes : Array[Int32]) -> AppendStatus {
  for sample in self.entries {
    if sample.codes == codes {
      return Duplicate
    }
  }
  for sample in standard_catalog.entries {
    if sample.codes == codes {
      return Duplicate
    }
  }
  if self.entries.length() < SAMPLE_ENTRIES {
    Available
  } else {
    Full
  }
}

///|
pub fn Catalog::add(
  self : Catalog,
  name~ : SampleName,
  root~ : RootPitch,
) -> Result[Catalog, String] {
  let codes = name_codes(name.0)
  match self.check_append(codes) {
    Duplicate => return Err("duplicate or reserved sample name '\{name.0}'")
    Full =>
      return Err("sample '\{name.0}' exceeds the \{SAMPLE_ENTRIES}-entry bank")
    Available => ()
  }
  let entries = self.entries.to_owned()
  entries.push(Sample::recording(entries.length(), codes, root))
  Ok({ entries: entries[:], })
}

///|
/// Compare the complete slot layout at admission, never during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.entries.length() >= base.entries.length() else { return false }
  for i, sample in base.entries {
    if self.entries[i] != sample {
      return false
    }
  }
  true
}
