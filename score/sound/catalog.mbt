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
/// An instrument of a catalog: the sound a score names, and the controls that
/// the patch behind it declares.
#derive(Eq, Debug)
pub struct Instrument {
  sound : Sound
  controls : ReadOnlyArray[ControlSpec]
}

///|
/// The control `name` its patch declares.
pub fn Instrument::control(
  self : Instrument,
  name : StringView,
) -> ControlSpec? {
  self.controls.iter().find_first(spec => spec.name[:] == name)
}

///|
/// A sample of a catalog: the sound a score names, and what loads it. `slot`
/// is its number in a `SampleStore`.
#derive(Eq, Debug)
pub struct Sample {
  sound : Sound
  slot : Int32
  waveform : SampleSource
}

///|
/// A snapshot sees only the immutable prefix published to it.
struct Catalog {
  samples : ArrayView[Sample]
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
  { samples: [][:], instruments: undeclared, }
}

///|
/// The built-in instruments before a bank gives them patches.
let undeclared : ReadOnlyArray[Instrument] = standard_instruments.map(sound => {
  sound,
  controls: [],
})

///|
let standard_catalog : Catalog = {
  samples: standard_samples[:],
  instruments: undeclared,
}

///|
pub fn Catalog::standard() -> Catalog {
  standard_catalog
}

///|
/// The samples in slot order.
pub fn Catalog::samples(self : Catalog) -> ArrayView[Sample] {
  self.samples
}

///|
/// The instruments in slot order.
pub fn Catalog::instruments(self : Catalog) -> ReadOnlyArray[Instrument] {
  self.instruments
}

///|
/// Every sound, the instruments first.
pub fn Catalog::sounds(self : Catalog) -> Iter[Sound] {
  self.instruments
  .iter()
  .map(instrument => instrument.sound)
  .concat(self.samples.iter().map(sample => sample.sound))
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
    self.instruments[code].sound
  } else {
    self.samples[-1 - code].sound
  }
}

///|
/// The entry of `sound`, when it is an instrument of this catalog.
pub fn Catalog::instrument(self : Catalog, sound : Sound) -> Instrument? {
  guard sound.source is Instrument(slot~) &&
    self.instruments.get(slot) is Some(instrument) &&
    instrument.sound == sound else {
    return None
  }
  Some(instrument)
}

///|
/// The entry of `sound`, when it is a sample of this catalog.
pub fn Catalog::sample(self : Catalog, sound : Sound) -> Sample? {
  guard sound.source is Sample(slot~) &&
    self.samples.get(slot) is Some(sample) &&
    sample.sound == sound else {
    return None
  }
  Some(sample)
}

///|
/// Whether a score that names `sound` can play it here.
pub fn Catalog::contains(self : Catalog, sound : Sound) -> Bool {
  self.instrument(sound) is Some(_) || self.sample(sound) is Some(_)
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
    if sample.sound.codes == codes {
      return Duplicate
    }
  }
  for sample in standard_samples {
    if sample.sound.codes == codes {
      return Duplicate
    }
  }
  for i in standard_instruments.length()..<self.instruments.length() {
    if self.instruments[i].sound.codes == codes {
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
/// Whether one of these instruments declares `spec`. A control is known by its
/// whole declaration: another bank can give its number to another control.
pub fn Catalog::declares(self : Catalog, spec : ControlSpec) -> Bool {
  spec.key
  is (OnsetParam(_, instrument=Some(slot))
  | FollowParam(_, instrument=Some(slot))) &&
  self.instruments.get(slot) is Some(instrument) &&
  instrument.controls.contains(spec)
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
  if self.find(name) is Some(_) {
    raise DuplicateName(name.to_owned())
  }
  guard self.instruments.length() < INSTRUMENT_ENTRIES else {
    raise BankFull(INSTRUMENT_ENTRIES)
  }
  let slot = self.instruments.length()
  let created : Instrument = {
    sound: {
      codes: name_codes(name),
      root,
      description,
      source: Instrument(slot~),
    },
    controls: controls_of(slot, controls),
  }
  {
    ..self,
    instruments: ReadOnlyArray::from_array([..self.instruments, created]),
  }
}

///|
/// The same sounds, each instrument with the controls that `declared` gives
/// for its slot.
#internal(sound_bank)
pub fn Catalog::with_controls(
  self : Catalog,
  declared : (Int32) -> ReadOnlyArray[ControlSpec],
) -> Catalog {
  let instruments = ReadOnlyArray::makei(self.instruments.length(), slot => Instrument::{
    ..self.instruments[slot],
    controls: controls_of(slot, declared(slot)),
  })
  { ..self, instruments, }
}

///|
/// Compare the complete slot layout, declared controls included, at admission,
/// never during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.samples.length() >= base.samples.length() &&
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
