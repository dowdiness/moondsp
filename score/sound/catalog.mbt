///|
pub const SAMPLE_ENTRIES : Int32 = 64

///|
/// Why registering a sample or host instrument name was rejected.
#non_exhaustive
#derive(Eq, Debug)
pub suberror SoundNameError {
  InvalidIdentifier(String)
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
fn is_valid_identifier(text : StringView) -> Bool {
  is_identifier(name_codes(text))
}

///|
/// Allocates nothing, for a name staged on the audio thread.
fn is_identifier(codes : Array[Int32]) -> Bool {
  guard codes.length() > 0 && codes.length() <= NAME_LIMIT else { return false }
  for i, code in codes {
    guard code.to_char() is Some(c) &&
      (c is ('A'..<='Z' | 'a'..<='z' | '_') || (i > 0 && c is ('0'..<='9'))) else {
      return false
    }
  }
  true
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
  /// For people choosing one; `None` when the host added it without saying.
  description : String?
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
/// A sample of a catalog: the sound a score names, and what loads it.
#derive(Eq, Debug)
pub struct Sample {
  sound : Sound
  /// For people choosing one; `None` when the host added it without saying.
  description : String?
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
let standard_catalog : Catalog = {
  samples: standard_samples[:],
  instruments: built_in_instruments,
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
  guard sound.kind is Instrument &&
    self.instruments.get(sound.slot) is Some(instrument) &&
    instrument.sound == sound else {
    return None
  }
  Some(instrument)
}

///|
/// The entry of `sound`, when it is a sample of this catalog.
pub fn Catalog::sample(self : Catalog, sound : Sound) -> Sample? {
  guard sound.kind is Sample &&
    self.samples.get(sound.slot) is Some(sample) &&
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
/// Allocates nothing: a `for in` over the instruments would allocate its
/// iterator.
fn Catalog::check_append(self : Catalog, codes : Array[Int32]) -> AppendStatus {
  for sample in self.samples {
    if sample.sound.codes == codes {
      return Duplicate
    }
  }
  for i in 0..<self.instruments.length() {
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
fn Catalog::check_new_name(
  self : Catalog,
  name : StringView,
) -> Unit raise SoundNameError {
  guard is_valid_identifier(name) else {
    raise InvalidIdentifier(name.to_owned())
  }
  if self.find(name) is Some(_) {
    raise DuplicateName(name.to_owned())
  }
}

///|
/// Register a recorded sample in this catalog's single sound namespace.
pub fn Catalog::add_sample(
  self : Catalog,
  name : StringView,
  root~ : @pitch.RootPitch,
) -> Catalog raise SoundNameError {
  self.check_new_name(name)
  guard self.samples.length() < SAMPLE_ENTRIES else {
    raise BankFull(SAMPLE_ENTRIES)
  }
  let slot = self.samples.length()
  let samples = [..self.samples, recording(slot, name_codes(name), root)]
  { ..self, samples: samples[:], }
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
  self.check_new_name(name)
  guard self.instruments.length() < INSTRUMENT_ENTRIES else {
    raise BankFull(INSTRUMENT_ENTRIES)
  }
  let slot = self.instruments.length()
  let created : Instrument = {
    sound: { codes: name_codes(name), root, kind: Instrument, slot, },
    description,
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
/// The same sounds, with `root` as the root of the instrument in `slot`.
#internal(sound_bank)
pub fn Catalog::with_root(
  self : Catalog,
  slot : Int32,
  root : @pitch.RootPitch,
) -> Catalog {
  let instruments = self.instruments.mapi((i, instrument) => {
    if i == slot {
      { ..instrument, sound: { ..instrument.sound, root, }, }
    } else {
      instrument
    }
  })
  { ..self, instruments, }
}

///|
/// Whether every score read with `base` plays the same here: each slot has the
/// same sound with the same controls or waveform. Compared at admission, never
/// during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.samples.length() >= base.samples.length() &&
    self.instruments.length() >= base.instruments.length() else {
    return false
  }
  for i, sample in base.samples {
    let own = self.samples[i]
    guard own.sound == sample.sound && own.waveform == sample.waveform else {
      return false
    }
  }
  for i in 0..<base.instruments.length() {
    let (own, instrument) = (self.instruments[i], base.instruments[i])
    guard own.sound == instrument.sound && own.controls == instrument.controls else {
      return false
    }
  }
  true
}

///|
/// One control name on every sound that declares it. Only a catalog makes one,
/// so no declaration can be paired with another sound, and none is empty.
#internal(score_compilation)
#derive(Eq, Debug)
pub struct DeclaredControl {
  name : String
  /// In slot order, each sound once.
  owners : ReadOnlyArray[(Sound, ControlSpec)]
}

///|
/// The control `name` of those `sounds` that declare it, `None` if none does.
#internal(score_compilation)
pub fn Catalog::declared(
  self : Catalog,
  name : String,
  on~ : ReadOnlyArray[Sound],
) -> DeclaredControl? {
  let named = FixedArray::make(self.instruments.length(), false)
  for sound in on {
    if self.instrument(sound) is Some(_) {
      named[sound.slot] = true
    }
  }
  let owners = self.instruments.filter_map(entry => {
    guard named[entry.sound.slot] else { return None }
    entry.control(name).map(spec => (entry.sound, spec))
  })
  if owners.is_empty() {
    None
  } else {
    Some({ name, owners, })
  }
}

///|
/// Whether each of the sounds has the same declaration here.
#internal(score_compilation)
pub fn Catalog::declares(self : Catalog, control : DeclaredControl) -> Bool {
  control.owners.all(owner => {
    self.instrument(owner.0) is Some(entry) && entry.controls.contains(owner.1)
  })
}

///|
/// The first sound whose range leaves `value` out.
#internal(score_compilation)
pub fn DeclaredControl::refusing(
  self : DeclaredControl,
  value : Double,
) -> (Sound, ControlSpec)? {
  self.owners.iter().find_first(owner => !owner.1.admits(value))
}
