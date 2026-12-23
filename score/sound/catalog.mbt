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
fn matches(codes : Array[Int32], text : StringView) -> Bool {
  guard codes.length() == text.length() else { return false }
  for i in 0..<codes.length() {
    if codes[i] != text[i].to_int() {
      return false
    }
  }
  true
}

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
  // A `for in` over a ReadOnlyArray allocates its iterator.
  for i in 0..<standard_instruments.length() {
    if standard_instruments[i].codes == codes {
      return Reserved
    }
  }
  Valid
}

///|
fn name_codes(name : StringView) -> Array[Int32] {
  Array::makei(name.length(), i => name[i].to_int())
}

///|
/// A snapshot sees only the immutable prefix published to it.
struct Catalog {
  samples : ArrayView[Sound]
  instruments : ReadOnlyArray[Sound]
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
  { samples: [][:], instruments: standard_instruments, }
}

///|
let standard_catalog : Catalog = {
  samples: standard_samples[:],
  instruments: standard_instruments,
}

///|
pub fn Catalog::standard() -> Catalog {
  standard_catalog
}

///|
/// The samples in slot order.
pub fn Catalog::samples(self : Catalog) -> ArrayView[Sound] {
  self.samples
}

///|
/// The instruments in slot order.
pub fn Catalog::instruments(self : Catalog) -> ReadOnlyArray[Sound] {
  self.instruments
}

///|
/// Every sound, the instruments first.
pub fn Catalog::sounds(self : Catalog) -> Iter[Sound] {
  self.instruments.iter().concat(self.samples.iter())
}

///|
pub fn Catalog::find(self : Catalog, name : StringView) -> Sound? {
  self.sounds().find_first(sound => matches(sound.codes, name))
}

///|
/// The sound a compiled score names by `Sound::code`. Allocates nothing.
#internal(score_compilation)
pub fn Catalog::sound_at(self : Catalog, code : Int32) -> Sound {
  if code >= 0 {
    self.instruments[code]
  } else {
    self.samples[-1 - code]
  }
}

///|
/// What a note plays where the score chooses no sound, with the controls that
/// its patch declares here.
#internal(score_compilation)
pub fn Catalog::default_sound(self : Catalog) -> Sound {
  self.sound_at(default_sound.code())
}

///|
/// Whether a score that holds `sound` can play it here. The entry may declare
/// controls that `sound` does not: `@sound.bass` declares none, and means the
/// bass of any bank. It cannot lack one, because the score may set it.
pub fn Catalog::contains(self : Catalog, sound : Sound) -> Bool {
  let entry = match sound.source {
    Instrument(slot~, ..) => self.instruments.get(slot)
    Sample(slot~, ..) => self.samples.get(slot)
  }
  guard entry is Some(entry) && entry.is_same_entry(sound) else { return false }
  match (sound.source, entry.source) {
    (Instrument(controls=held, ..), Instrument(controls~, ..)) =>
      held.iter().all(spec => controls.contains(spec))
    _ => true
  }
}

///|
priv enum AppendStatus {
  Available
  Duplicate
  Full
}

///|
/// Factory names and host instruments are reserved even in catalogs built from
/// empty(). Uses an index loop starting past the built-ins (already rejected
/// by `check_name`) so `CatalogBuffer::stage` stays strictly zero-allocation.
fn Catalog::check_append(self : Catalog, codes : Array[Int32]) -> AppendStatus {
  for sample in self.samples {
    if sample.codes == codes {
      return Duplicate
    }
  }
  for sample in standard_samples {
    if sample.codes == codes {
      return Duplicate
    }
  }
  for i in standard_instruments.length()..<self.instruments.length() {
    if self.instruments[i].codes == codes {
      return Duplicate
    }
  }
  if self.samples.length() < SAMPLE_ENTRIES {
    Available
  } else {
    Full
  }
}

///|
fn is_reserved_name(name : StringView) -> Bool {
  standard_catalog.find(name) is Some(_)
}

///|
fn has_name(sounds : Iter[Sound], name : StringView) -> Bool {
  sounds.any(sound => matches(sound.codes, name))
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
  if self.find(name) is Some(_) {
    raise DuplicateName(name.to_owned())
  }
  guard self.samples.length() < SAMPLE_ENTRIES else {
    raise BankFull(SAMPLE_ENTRIES)
  }
  let slot = self.samples.length()
  let samples = [..self.samples, recording(slot, name_codes(name), root)]
  { ..self, samples: samples[:], }
}

///|
/// Validate and allocate the next host instrument slot on top of `existing`.
/// Internal helper shared by `Catalog::add_instrument` and `player::Sounds`.
#internal(sound_bank)
pub fn append_instrument(
  existing : ReadOnlyArray[Sound],
  name : StringView,
  description? : String,
  controls~ : ReadOnlyArray[ControlSpec] = [],
  root~ : @pitch.RootPitch = default_root,
) -> Sound raise SoundNameError {
  validate_identifier_and_reserved(name)
  if has_name(existing.iter(), name) {
    raise DuplicateName(name.to_owned())
  }
  guard existing.length() < INSTRUMENT_ENTRIES else {
    raise BankFull(INSTRUMENT_ENTRIES)
  }
  let slot = existing.length()
  {
    codes: name_codes(name),
    root,
    description,
    source: Instrument(slot~, controls=controls_of(slot, controls)),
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
    self.instruments.get(number)
    is Some({ source: Instrument(controls~, ..), .. }) else {
    return None
  }
  controls.iter().find_first(spec => spec.key == key)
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
  if has_name(self.samples.iter(), name) {
    raise DuplicateName(name.to_owned())
  }
  let created = append_instrument(
    self.instruments,
    name,
    description?,
    controls~,
    root~,
  )
  let instruments = [..self.instruments, created]
  { ..self, instruments: ReadOnlyArray::from_array(instruments), }
}

///|
/// Attach a validated instrument table to a sample catalog, rejecting any
/// collision with local samples in `self`.
#internal(sound_bank)
pub fn Catalog::with_instruments(
  self : Catalog,
  instruments : ReadOnlyArray[Sound],
) -> Catalog raise SoundNameError {
  guard instruments.length() >= standard_instruments.length() else {
    raise InvalidIdentifier("missing standard instruments")
  }
  for i, inst in instruments {
    guard inst.code() == i else { raise InvalidIdentifier(inst.name()) }
    if i < standard_instruments.length() {
      guard inst.codes == standard_instruments[i].codes else {
        raise InvalidIdentifier("standard instrument prefix mismatch")
      }
      continue
    }
    let name = inst.name()
    if is_reserved_name(name[:]) {
      raise ReservedName(name)
    }
    if has_name(self.samples.iter(), name[:]) {
      raise DuplicateName(name)
    }
  }
  { ..self, instruments, }
}

///|
/// Compare the complete slot layout at admission, never during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.samples.length() >= base.samples.length() else { return false }
  guard self.instruments.length() >= standard_instruments.length() &&
    base.instruments.length() >= standard_instruments.length() &&
    self.instruments.length() >= base.instruments.length() else {
    return false
  }
  for i, sample in base.samples {
    if self.samples[i] != sample {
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
