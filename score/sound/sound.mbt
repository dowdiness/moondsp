///|
/// A built-in drum, played with `s("name")` or constructed directly by hosts.
#derive(Eq, Debug)
pub(all) enum Drum {
  Bd
  Sd
  Cp
  Hh
  Oh
}

///|
pub extend Drum with Eq::{not_equal, equal}

///|
pub extend Drum with Debug::{to_repr}

///|
/// Every drum, so a host can give each one a voice pool. Blackbox tests check
/// this list against directly constructed variants with an exhaustive match.
pub fn Drum::all() -> Array[Drum] {
  [Bd, Sd, Cp, Hh, Oh]
}

///|
pub fn Drum::name(self : Drum) -> String {
  match self {
    Bd => "bd"
    Sd => "sd"
    Cp => "cp"
    Hh => "hh"
    Oh => "oh"
  }
}

///|
/// What the drum is, for people choosing one.
pub fn Drum::description(self : Drum) -> String {
  match self {
    Bd => "kick drum"
    Sd => "snare drum"
    Cp => "hand clap"
    Hh => "closed hi-hat"
    Oh => "open hi-hat"
  }
}

///|
pub fn Drum::parse(name : String) -> Drum? {
  Drum::all().iter().find_first(drum => drum.name() == name)
}

///|
/// Maximum total instruments (built-in + host-defined) in one catalog.
/// Together with 1 sampler pool and 5 drum pools, fits cleanly in a 64-bit
/// follower mask (62 <= 63).
pub const INSTRUMENT_ENTRIES : Int32 = 56

///|
/// A pitched instrument issued by a catalog (built-in or host-defined),
/// chosen with `.s("name")` or constructed via its standard accessors.
/// Reference-typed readonly struct so audio-thread onset recording copies a
/// single pointer with zero WasmGC allocations.
#derive(Eq, Debug)
struct Instrument {
  name : String
  slot : Int32
  description : String?
  controls : ReadOnlyArray[ControlSpec]
}

///|
pub extend Instrument with Eq::{not_equal, equal}

///|
pub extend Instrument with Debug::{to_repr}

///|
let triangle_instrument : Instrument = {
  name: "triangle",
  slot: 0,
  controls: [],
  description: Some("soft triangle tone"),
}

///|
let bass_instrument : Instrument = {
  name: "bass",
  slot: 1,
  controls: [],
  description: Some("bass line"),
}

///|
let pad_instrument : Instrument = {
  name: "pad",
  slot: 2,
  controls: [],
  description: Some("slow-swelling pad"),
}

///|
let pluck_instrument : Instrument = {
  name: "pluck",
  slot: 3,
  controls: [],
  description: Some("short plucked note"),
}

///|
let sawtooth_instrument : Instrument = {
  name: "sawtooth",
  slot: 4,
  controls: [],
  description: Some("bright sawtooth lead"),
}

///|
let standard_instruments : ReadOnlyArray[Instrument] = [
  triangle_instrument, bass_instrument, pad_instrument, pluck_instrument, sawtooth_instrument,
]

///|
pub fn Instrument::triangle() -> Instrument {
  triangle_instrument
}

///|
pub fn Instrument::bass() -> Instrument {
  bass_instrument
}

///|
pub fn Instrument::pad() -> Instrument {
  pad_instrument
}

///|
pub fn Instrument::pluck() -> Instrument {
  pluck_instrument
}

///|
pub fn Instrument::sawtooth() -> Instrument {
  sawtooth_instrument
}

///|
/// Every standard instrument, the default first, in slot order.
pub fn Instrument::all() -> Array[Instrument] {
  [
    triangle_instrument, bass_instrument, pad_instrument, pluck_instrument, sawtooth_instrument,
  ]
}

///|
/// The instrument a note plays without `.s`.
pub fn Instrument::default() -> Instrument {
  triangle_instrument
}

///|
pub fn Instrument::name(self : Instrument) -> String {
  self.name
}

///|
pub fn Instrument::number(self : Instrument) -> Int32 {
  self.slot
}

///|
/// What the instrument plays, for people choosing one.
pub fn Instrument::description(self : Instrument) -> String {
  match self.description {
    Some(text) => text
    None => "host instrument"
  }
}

///|
/// A generator is part of the catalog entry. Its display name and slot
/// never decide which waveform to synthesize.
#derive(Eq, Debug)
pub enum Generator {
  Ping
  Burst
}

///|
/// How a sample gets its waveform (ADR-0026).
#derive(Eq, Debug)
pub enum SampleSource {
  Generated(Generator)
  Recorded
}

///|
pub extend SampleSource with Eq::{not_equal, equal}

///|
pub extend SampleSource with Debug::{to_repr}

///|
pub fn SampleSource::name(self : SampleSource) -> String {
  match self {
    Generated(_) => "generated"
    Recorded => "recorded"
  }
}

///|
/// What a score event plays: a drum hit, an instrument note at a pitch (a
/// MIDI note number), or a recorded sample at a pitch; a sample plays as
/// recorded at its `root_pitch` (ADR-0026 Decision 3).
#derive(Eq, Debug)
pub(all) enum Sound {
  Hit(Drum)
  Note(Instrument, pitch~ : Double)
  Play(Sample, pitch~ : Double)
}

///|
pub extend Sound with Eq::{not_equal, equal}

///|
pub extend Sound with Debug::{to_repr}

///|
/// Describes the sound for pattern content: equal content, equal sound.
pub fn Sound::content(self : Sound) -> String {
  match self {
    Hit(drum) => "hit:\{drum.name()}"
    Note(instrument, pitch~) => "note:\{instrument.name()}:\{pitch}"
    Play(sample, pitch~) => "play:\{sample.name()}:\{pitch}"
  }
}

///|
/// Declared named controls on this instrument (empty for built-in instruments).
pub fn Instrument::controls(self : Instrument) -> ReadOnlyArray[ControlSpec] {
  self.controls
}

///|
/// Look up a declared named control on this instrument.
pub fn Instrument::resolve_control(
  self : Instrument,
  name : StringView,
) -> ControlSpec? {
  for spec in self.controls {
    if spec.name[:] == name {
      return Some(spec)
    }
  }
  None
}

///|
/// Return a copy of this instrument at the same slot with replaced `controls`.
#internal(sound_bank)
pub fn Instrument::with_controls(
  self : Instrument,
  controls : ReadOnlyArray[ControlSpec],
) -> Instrument {
  { ..self, controls, }
}
