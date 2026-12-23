///|
pub const SAMPLE_ENTRIES : Int32 = 64

///|
/// Why registering a sample or host instrument name was rejected.
#non_exhaustive
#derive(Eq, Debug)
pub suberror SoundNameError {
  InvalidIdentifier(String)
  ReservedName(String)
  DuplicateName(String)
  BankFull(Int32)
}

///|
pub impl Show for SoundNameError with fn output(self, logger) {
  match self {
    InvalidIdentifier(name) =>
      logger.write_string(
        "invalid sound name '\{name}': expected a Mini identifier of at most 64 characters",
      )
    ReservedName(name) => logger.write_string("reserved sound name '\{name}'")
    DuplicateName(name) => logger.write_string("duplicate sound name '\{name}'")
    BankFull(limit) =>
      logger.write_string(
        "cannot register more than \{limit} entries in one catalog",
      )
  }
}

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
fn matches_view(codes : Array[Int32], text : StringView) -> Bool {
  guard codes.length() == text.length() else { return false }
  for i in 0..<codes.length() {
    if codes[i] != text[i].to_int() {
      return false
    }
  }
  true
}

///|
let reserved_names : Array[String] = Instrument::all().map(i => i.name())

///|
priv enum NameStatus {
  Valid
  Invalid
  Reserved
}

///|
fn is_valid_identifier(raw : StringView) -> Bool {
  guard raw.length() > 0 && raw.length() <= NAME_LIMIT else { return false }
  lexmatch raw {
    (re"^[A-Za-z_][A-Za-z0-9_]*$", after=_) => true
    _ => false
  }
}

///|
fn check_name(codes : Array[Int32]) -> NameStatus {
  guard codes.length() > 0 && codes.length() <= NAME_LIMIT else {
    return Invalid
  }
  for i in 0..<codes.length() {
    let code = codes[i]
    guard code.to_char() is Some(c) else { return Invalid }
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
/// Only a catalog issues a resolved sample. Its slot belongs to that layout.
#derive(Eq, Debug)
struct Sample {
  codes : Array[Int32]
  mut root : @pitch.RootPitch
  slot : Int32
  description : String?
  source : SampleSource
}

///|
fn Sample::recording(
  slot : Int32,
  codes : Array[Int32],
  root : @pitch.RootPitch,
) -> Sample {
  { codes, root, slot, source: Recorded, description: None, }
}

///|
pub fn Sample::name(self : Sample) -> String {
  let text = StringBuilder()
  for code in self.codes {
    if code.to_char() is Some(ch) {
      text.write_char(ch)
    }
  }
  text.to_string()
}

///|
pub fn Sample::root_pitch(self : Sample) -> @pitch.RootPitch {
  self.root
}

///|
pub fn Sample::number(self : Sample) -> Int32 {
  self.slot
}

///|
/// What the sample is, for people choosing one; `None` when the host added it
/// without saying.
pub fn Sample::description(self : Sample) -> String? {
  self.description
}

///|
pub fn Sample::source(self : Sample) -> SampleSource {
  self.source
}

///|
/// A snapshot sees only the immutable prefix published to it.
struct Catalog {
  entries : ArrayView[Sample]
  instruments : ReadOnlyArray[Instrument]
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
  { entries: [][:], instruments: standard_instruments, }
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
      codes: name_codes(name),
      root: @pitch.RootPitch::assume_valid(midi),
      slot: entries.length(),
      description: Some(description),
      source,
    })
  }
  add("ping", 69, "decaying sine ping", Generated(Ping))
  add("burst", 60, "short noise burst", Generated(Burst))
  add("piano_c2", 36, "grand piano, C2", Recorded)
  add("piano_c4", 60, "grand piano, C4", Recorded)
  add("piano_c6", 84, "grand piano, C6", Recorded)
  add("upright_a4", 69, "upright piano, A4", Recorded)
  add("mbira_e3", 52, "mbira, E3", Recorded)
  add("mbira_b4", 71, "mbira, B4", Recorded)
  add("mbira_fs5", 78, "mbira, F#5", Recorded)
  add("kalimba_cs5", 73, "kalimba, C#5", Recorded)
  add("kalimba_g5", 79, "kalimba, G5", Recorded)
  { entries: entries[:], instruments: standard_instruments, }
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
pub fn Catalog::sample_at(self : Catalog, slot : Int32) -> Sample? {
  self.entries.get(slot)
}

///|
pub fn Catalog::sample(self : Catalog, name : StringView) -> Sample? {
  for sample in self.entries {
    if matches_view(sample.codes, name) {
      return Some(sample)
    }
  }
  None
}

///|
pub fn Catalog::instruments(self : Catalog) -> ReadOnlyArray[Instrument] {
  self.instruments
}

///|
pub fn Catalog::instrument_at(self : Catalog, slot : Int32) -> Instrument? {
  self.instruments.get(slot)
}

///|
pub fn Catalog::instrument(self : Catalog, name : StringView) -> Instrument? {
  for i in 0..<self.instruments.length() {
    let instrument = self.instruments[i]
    if instrument.name[:] == name {
      return Some(instrument)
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
/// Factory names and host instruments are reserved even in catalogs built from
/// empty(). Uses an index loop starting past the 5 built-ins (already rejected
/// by `check_name`) so `CatalogBuffer::stage` stays strictly zero-allocation.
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
  for i in standard_instruments.length()..<self.instruments.length() {
    if matches(codes, self.instruments[i].name) {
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
fn is_reserved_name(name : StringView) -> Bool {
  for reserved in reserved_names {
    if reserved[:] == name {
      return true
    }
  }
  for sample in standard_catalog.entries {
    if matches_view(sample.codes, name) {
      return true
    }
  }
  false
}

///|
fn has_sample(entries : ArrayView[Sample], name : StringView) -> Bool {
  for sample in entries {
    if matches_view(sample.codes, name) {
      return true
    }
  }
  false
}

///|
fn has_instrument(
  instruments : ReadOnlyArray[Instrument],
  start : Int32,
  name : StringView,
) -> Bool {
  for i in start..<instruments.length() {
    if instruments[i].name[:] == name {
      return true
    }
  }
  false
}

///|
fn validate_identifier_and_reserved(
  name : StringView,
) -> Unit raise SoundNameError {
  guard is_valid_identifier(name) else {
    raise InvalidIdentifier(name.to_owned())
  }
  if is_reserved_name(name) {
    raise ReservedName(name.to_owned())
  }
}

///|
/// Register a recorded sample in this catalog's single sound namespace.
pub fn Catalog::add_sample(
  self : Catalog,
  name : StringView,
  root~ : @pitch.RootPitch,
) -> Catalog raise SoundNameError {
  validate_identifier_and_reserved(name)
  if has_sample(self.entries, name) ||
    has_instrument(self.instruments, standard_instruments.length(), name) {
    raise DuplicateName(name.to_owned())
  }
  guard self.entries.length() < SAMPLE_ENTRIES else {
    raise BankFull(SAMPLE_ENTRIES)
  }
  let entries = self.entries.to_owned()
  entries.push(
    Sample::recording(entries.length(), name_codes(name.to_owned()), root),
  )
  { entries: entries[:], instruments: self.instruments, }
}

///|
/// Validate and allocate the next host instrument slot on top of `existing`.
/// Internal helper shared by `Catalog::add_instrument` and `player::Sounds`.
#internal(sound_bank)
pub fn append_instrument(
  existing : ReadOnlyArray[Instrument],
  name : StringView,
  description? : String,
  controls~ : ReadOnlyArray[ControlSpec] = [],
  root~ : @pitch.RootPitch = default_root,
  pitched~ : Bool = true,
) -> Instrument raise SoundNameError {
  validate_identifier_and_reserved(name)
  if has_instrument(existing, standard_instruments.length(), name) {
    raise DuplicateName(name.to_owned())
  }
  guard existing.length() < INSTRUMENT_ENTRIES else {
    raise BankFull(INSTRUMENT_ENTRIES)
  }
  let slot = existing.length()
  {
    name: name.to_owned(),
    slot,
    description,
    controls: controls_of(slot, controls),
    root,
    pitched,
  }
}

///|
/// The declaration behind `key`, when one of this catalog's instruments has it.
pub fn Catalog::declared_control(
  self : Catalog,
  key : @control.Control,
) -> ControlSpec? {
  guard key
    is (OnsetParam(_, instrument=Some(number))
    | FollowParam(_, instrument=Some(number))) &&
    self.instrument_at(number) is Some(instrument) else {
    return None
  }
  instrument.controls.iter().find_first(spec => spec.key == key)
}

///|
/// Register a host-defined instrument in this catalog's single sound namespace.
/// `s("name")` plays it at `root`.
pub fn Catalog::add_instrument(
  self : Catalog,
  name : StringView,
  description? : String,
  controls~ : ReadOnlyArray[ControlSpec] = [],
  root~ : @pitch.RootPitch = default_root,
) -> Catalog raise SoundNameError {
  validate_identifier_and_reserved(name)
  if has_sample(self.entries, name) {
    raise DuplicateName(name.to_owned())
  }
  let created = append_instrument(
    self.instruments,
    name,
    description?,
    controls~,
    root~,
  )
  let next_slot = self.instruments.length()
  let instruments = ReadOnlyArray::makei(next_slot + 1, i => {
    if i < next_slot {
      self.instruments[i]
    } else {
      created
    }
  })
  { entries: self.entries, instruments, }
}

///|
/// Attach a validated instrument table to a sample catalog, rejecting any
/// collision with local samples in `self`.
#internal(sound_bank)
pub fn Catalog::with_instruments(
  self : Catalog,
  instruments : ReadOnlyArray[Instrument],
) -> Catalog raise SoundNameError {
  guard instruments.length() >= standard_instruments.length() else {
    raise InvalidIdentifier("missing standard instruments")
  }
  for i in 0..<standard_instruments.length() {
    if instruments[i].slot != standard_instruments[i].slot ||
      instruments[i].name != standard_instruments[i].name {
      raise InvalidIdentifier("standard instrument prefix mismatch")
    }
  }
  for i in standard_instruments.length()..<instruments.length() {
    let inst = instruments[i]
    guard inst.slot == i else { raise InvalidIdentifier(inst.name) }
    if is_reserved_name(inst.name[:]) {
      raise ReservedName(inst.name)
    }
    if has_sample(self.entries, inst.name[:]) {
      raise DuplicateName(inst.name)
    }
  }
  { entries: self.entries, instruments, }
}

///|
/// Compare the complete slot layout at admission, never during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.entries.length() >= base.entries.length() else { return false }
  guard self.instruments.length() >= standard_instruments.length() &&
    base.instruments.length() >= standard_instruments.length() &&
    self.instruments.length() >= base.instruments.length() else {
    return false
  }
  for i, sample in base.entries {
    if self.entries[i] != sample {
      return false
    }
  }
  for i in 0..<base.instruments.length() {
    if self.instruments[i] != base.instruments[i] {
      return false
    }
  }
  true
}
