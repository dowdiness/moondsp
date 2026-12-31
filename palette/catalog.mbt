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
  shaping : Shaping
  origin : SoundOrigin
}

///|
/// Where an instrument is defined.
#derive(Eq, Debug)
pub(all) enum SoundOrigin {
  /// In the text of the score. The names of its controls come before the methods of
  /// Mini.
  Text
  /// In the program: built in, or added by the host.
  Host
}

///|
/// What a score can do to the envelope of a sound, how its level moves within a note.
#derive(Eq, Debug)
pub(all) enum Shaping {
  /// Nothing.
  Fixed
  /// Change its attack, decay, sustain and release. A hold takes the place of its
  /// decay and sustain.
  Parts
  /// Change them and its hold, each by itself. A note keeps those it starts with.
  Whole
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
/// What to say of it where every sample is described.
pub fn Sample::summary(self : Sample) -> String {
  self.description.unwrap_or("recorded at \{self.sound.root.name()}")
}

///|
/// The built-in sounds and those that a host, a project or a text adds. A sound
/// that was added comes before a built-in one with its name, so new built-in
/// sounds change nothing for it. Two added sounds need different names.
///
/// A snapshot sees only the immutable prefix published to it.
#derive(Eq, Debug)
struct Catalog {
  samples : ArrayView[Sample]
  instruments : ReadOnlyArray[Instrument]
  parts : ReadOnlyArray[Part]
  effects : ReadOnlyArray[Effect]
}

///|
/// A sound of a text that a note cannot play: `input` has no value.
#derive(Eq, Debug)
priv struct Part {
  name : String
  input : String
}

///|
/// A sound of a text that works on what stands before it. A score writes it after a
/// phrase, as a method.
#derive(Eq, Debug)
pub struct Effect {
  name : String
  /// Without what stands before it, in the order in which a score gives them.
  inputs : ReadOnlyArray[EffectInput]
  /// Why it cannot stand after a phrase, though other sounds can use it.
  refusal : String?
}

///|
#internal(sound_bank)
pub fn Effect::Effect(
  name : String,
  inputs~ : Array[EffectInput],
  refusal~ : String?,
) -> Effect {
  { name, inputs: ReadOnlyArray::from_array(inputs), refusal, }
}

///|
/// An input of an effect that a score gives in brackets.
#internal(sound_bank)
#derive(Eq, Debug)
pub(all) struct EffectInput {
  name : String
  /// Whether it has no value by itself.
  is_needed : Bool
}

///|
/// What a score gives to one input of an effect.
#internal(sound_bank)
pub(all) struct EffectValue {
  /// Where it is written.
  at : Int32
  /// The numbers between which it stays.
  least : Double
  most : Double
  /// Whether a pattern leaves it out at times. The input then has its own value.
  may_rest : Bool
}

///|
/// Whether it is one number.
pub fn EffectValue::is_fixed(self : EffectValue) -> Bool {
  self.least == self.most && !self.may_rest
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
  parts: [],
  effects: [],
}

///|
pub fn Catalog::standard() -> Catalog {
  standard_catalog
}

///|
/// The samples in slot order, also those that no score can name.
pub fn Catalog::samples(self : Catalog) -> ArrayView[Sample] {
  self.samples
}

///|
/// The instruments in slot order, also those that no score can name.
pub fn Catalog::instruments(self : Catalog) -> ReadOnlyArray[Instrument] {
  self.instruments
}

///|
/// Whether it is one of the standard catalog. Slots never move.
pub fn Sound::is_built_in(self : Sound) -> Bool {
  match self.kind {
    Instrument => self.slot < built_in_instruments.length()
    Sample => self.slot < standard_samples.length()
  }
}

///|
fn Catalog::all(self : Catalog) -> Iter[Sound] {
  self.instruments
  .iter()
  .map(instrument => instrument.sound)
  .concat(self.samples.iter().map(sample => sample.sound))
}

///|
/// Every sound that a score can name, the instruments first.
pub fn Catalog::sounds(self : Catalog) -> Iter[Sound] {
  self.all().filter(sound => self.names(sound))
}

///|
fn Catalog::all_added(self : Catalog) -> Iter[Sound] {
  self.all().filter(sound => !sound.is_built_in())
}

///|
/// The added sound called `name`.
fn Catalog::added(self : Catalog, name : StringView) -> Sound? {
  self.all_added().find_first(sound => matches(sound.codes, name))
}

///|
/// The sound that a score means by `name`.
pub fn Catalog::find(self : Catalog, name : StringView) -> Sound? {
  match self.added(name) {
    Some(sound) => Some(sound)
    None if self.takes_name(name) => None
    None =>
      standard_catalog.all().find_first(sound => matches(sound.codes, name))
  }
}

///|
/// Whether a sound of the text that no note can play has this name.
fn Catalog::takes_name(self : Catalog, name : StringView) -> Bool {
  self.effect(name) is Some(_) || self.missing_input(name) is Some(_)
}

///|
/// The input that has no value, when `name` is a sound of the text that is only
/// a part of others.
pub fn Catalog::missing_input(self : Catalog, name : StringView) -> String? {
  self.parts
  .iter()
  .find_first(part => part.name[:] == name)
  .map(part => part.input)
}

///|
/// The effects of the text, in the order in which they are written.
pub fn Catalog::effects(self : Catalog) -> ReadOnlyArray[Effect] {
  self.effects
}

///|
/// The effect that a score means by `.name(…)`, and its place among `effects`.
pub fn Catalog::effect(self : Catalog, name : StringView) -> (Int32, Effect)? {
  for i, effect in self.effects {
    if effect.name[:] == name {
      return Some((i, effect))
    }
  }
  None
}

///|
/// What a note of a text plays without `.s`: the built-in one, or the added
/// sound with its name.
pub fn Catalog::default_sound(self : Catalog) -> Sound {
  self.added(default_sound.name()).unwrap_or(default_sound)
}

///|
/// Whether a score can name `sound`: no added one, and no part of the text, has
/// taken its name.
pub fn Catalog::names(self : Catalog, sound : Sound) -> Bool {
  self.contains(sound) &&
  !(sound.is_built_in() &&
  (
    self.all_added().any(added => added.codes == sound.codes) ||
    self.takes_name(sound.name())
  ))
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
/// Only the added sounds hold their names. Allocates nothing: a `for in` over the
/// instruments would allocate its iterator.
fn Catalog::check_append(self : Catalog, codes : Array[Int32]) -> AppendStatus {
  for i in standard_samples.length()..<self.samples.length() {
    if self.samples[i].sound.codes == codes {
      return Duplicate
    }
  }
  for i in built_in_instruments.length()..<self.instruments.length() {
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
  if self.added(name) is Some(_) || self.takes_name(name) {
    raise DuplicateName(name.to_owned())
  }
}

///|
/// Declare a sample whose waveform the host supplies separately. For a
/// WAV or FLAC file use `add_recording` instead.
pub fn Catalog::add_sample(
  self : Catalog,
  name : StringView,
  root~ : @pitch.RootPitch,
) -> Catalog raise SoundNameError {
  self.append_sample(name, root, External)
}

///|
fn Catalog::append_sample(
  self : Catalog,
  name : StringView,
  root : @pitch.RootPitch,
  waveform : SampleSource,
) -> Catalog raise SoundNameError {
  self.check_new_name(name)
  guard self.samples.length() < SAMPLE_ENTRIES else {
    raise BankFull(SAMPLE_ENTRIES)
  }
  let slot = self.samples.length()
  let samples = [
    ..self.samples,
    recording(slot, name_codes(name), root, waveform),
  ]
  { ..self, samples: samples[:], }
}

///|
/// Add an instrument. `s("name")` plays it at `root`.
pub fn Catalog::add_instrument(
  self : Catalog,
  name : StringView,
  description? : String,
  controls~ : ReadOnlyArray[ControlSpec] = [],
  root~ : @pitch.RootPitch = default_root,
  shaping~ : Shaping = Parts,
  origin~ : SoundOrigin = Host,
) -> Catalog raise SoundNameError {
  self.check_new_name(name)
  guard self.instruments.length() < INSTRUMENT_ENTRIES else {
    raise BankFull(INSTRUMENT_ENTRIES)
  }
  let slot = self.instruments.length()
  let created : Instrument = {
    sound: { codes: name_codes(name), root, kind: Instrument, slot, },
    description,
    controls,
    shaping,
    origin,
  }
  {
    ..self,
    instruments: ReadOnlyArray::from_array([..self.instruments, created]),
  }
}

///|
/// Say of a sound of the text why a note cannot play it: it does not give `input`.
/// No score of the text means a built-in sound by `name`.
#internal(sound_bank)
pub fn Catalog::add_part(
  self : Catalog,
  name : String,
  input~ : String,
) -> Catalog raise SoundNameError {
  self.check_new_name(name)
  let parts = ReadOnlyArray::from_array([..self.parts, { name, input, }])
  { ..self, parts, }
}

///|
/// Add a sound of the text that a score can write after a phrase.
#internal(sound_bank)
pub fn Catalog::add_effect(
  self : Catalog,
  effect : Effect,
) -> Catalog raise SoundNameError {
  self.check_new_name(effect.name)
  { ..self, effects: ReadOnlyArray::from_array([..self.effects, effect]), }
}

///|
/// The same sounds, each instrument with the controls that `declared` gives
/// for its slot, and the shaping.
#internal(sound_bank)
pub fn Catalog::with_controls(
  self : Catalog,
  declared : (Int32) -> (ReadOnlyArray[ControlSpec], Shaping),
) -> Catalog {
  let instruments = ReadOnlyArray::makei(self.instruments.length(), slot => {
    let (controls, shaping) = declared(slot)
    Instrument::{ ..self.instruments[slot], controls, shaping, }
  })
  { ..self, instruments, }
}

///|
/// The same instruments and effects, with the samples of `other`, which has all of these.
#internal(sound_bank)
pub fn Catalog::with_samples_of(self : Catalog, other : Catalog) -> Catalog {
  { ..self, samples: other.samples, }
}

///|
/// Whether every score read with `base` plays the same here: each slot has the
/// same sound with the same controls or waveform. Compared at admission, never
/// during rendering.
pub fn Catalog::extends_layout(self : Catalog, base : Catalog) -> Bool {
  guard self.samples.length() >= base.samples.length() &&
    self.instruments.length() >= base.instruments.length() &&
    self.effects.length() >= base.effects.length() else {
    return false
  }
  for i, effect in base.effects {
    guard self.effects[i] == effect else { return false }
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
/// What a score can do to the envelope of `sound`.
pub fn Catalog::shaping(self : Catalog, sound : Sound) -> Shaping {
  match self.instrument(sound) {
    Some(instrument) => instrument.shaping
    None => Parts
  }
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
