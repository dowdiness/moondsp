///|
/// Maximum total instruments (built-in + host-defined) in one catalog.
/// Together with 1 sampler pool, fits cleanly in a 64-bit follower mask
/// (62 <= 63).
pub const INSTRUMENT_ENTRIES : Int32 = 61

///|
/// An instrument issued by a catalog (built-in or host-defined): a drum, a synth,
/// or a host's own. Reference-typed readonly struct so audio-thread onset
/// recording copies a single pointer with zero WasmGC allocations.
#derive(Debug)
struct Instrument {
  name : String
  slot : Int32
  description : String?
  controls : ReadOnlyArray[ControlSpec]
  root : @pitch.RootPitch
  pitched : Bool
}

///|
/// Whether both are the same entry of a catalog. `pitched` is left out: it is
/// found in a patch, and a catalog made without patches cannot know it.
pub impl Eq for Instrument with fn equal(self, other) {
  let { name, slot, description, controls, root, pitched: _, } = self
  name == other.name &&
  slot == other.slot &&
  description == other.description &&
  controls == other.controls &&
  root == other.root
}

///|
/// Where an instrument plays when neither the score nor its host says.
let default_root : @pitch.RootPitch = @pitch.RootPitch::assume_valid(60.0)

///|
fn built_in(
  slot : Int32,
  name : String,
  description : String,
  root~ : @pitch.RootPitch = default_root,
  pitched~ : Bool,
) -> Instrument {
  { name, slot, description: Some(description), controls: [], root, pitched, }
}

///|
let kick_instrument : Instrument = built_in(0, "bd", "kick drum", pitched=false)

///|
let snare_instrument : Instrument = built_in(
  1,
  "sd",
  "snare drum",
  pitched=false,
)

///|
let clap_instrument : Instrument = built_in(2, "cp", "hand clap", pitched=false)

///|
let closed_hat_instrument : Instrument = built_in(
  3,
  "hh",
  "closed hi-hat",
  pitched=false,
)

///|
let open_hat_instrument : Instrument = built_in(
  4,
  "oh",
  "open hi-hat",
  pitched=false,
)

///|
let triangle_instrument : Instrument = built_in(
  5,
  "triangle",
  "soft triangle tone",
  pitched=true,
)

///|
let bass_instrument : Instrument = built_in(
  6,
  "bass",
  "bass line",
  root=@pitch.RootPitch::assume_valid(36.0),
  pitched=true,
)

///|
let pad_instrument : Instrument = built_in(
  7,
  "pad",
  "slow-swelling pad",
  pitched=true,
)

///|
let pluck_instrument : Instrument = built_in(
  8,
  "pluck",
  "short plucked note",
  pitched=true,
)

///|
let sawtooth_instrument : Instrument = built_in(
  9,
  "sawtooth",
  "bright sawtooth lead",
  pitched=true,
)

///|
let standard_instruments : ReadOnlyArray[Instrument] = [
  kick_instrument, snare_instrument, clap_instrument, closed_hat_instrument, open_hat_instrument,
  triangle_instrument, bass_instrument, pad_instrument, pluck_instrument, sawtooth_instrument,
]

///|
pub fn Instrument::kick() -> Instrument {
  kick_instrument
}

///|
pub fn Instrument::snare() -> Instrument {
  snare_instrument
}

///|
pub fn Instrument::clap() -> Instrument {
  clap_instrument
}

///|
pub fn Instrument::closed_hat() -> Instrument {
  closed_hat_instrument
}

///|
pub fn Instrument::open_hat() -> Instrument {
  open_hat_instrument
}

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
/// Every built-in instrument in slot order, so a host can give each one a voice.
pub fn Instrument::all() -> Array[Instrument] {
  standard_instruments.iter().collect()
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
pub fn Instrument::description(self : Instrument) -> String? {
  self.description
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
pub fn SampleSource::name(self : SampleSource) -> String {
  match self {
    Generated(_) => "generated"
    Recorded => "recorded"
  }
}

///|
/// What a score event plays: an instrument or a recorded sample, at a pitch (a
/// MIDI note number). Written with `s("name")`, it plays at its root pitch
/// (ADR-0050).
#derive(Eq, Debug)
pub(all) enum Sound {
  Note(Instrument, pitch~ : Double)
  Play(Sample, pitch~ : Double)
}

///|
/// Describes the sound for pattern content: equal content, equal sound.
pub fn Sound::content(self : Sound) -> String {
  match self {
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
/// The pitch it plays at where the score writes none.
pub fn Instrument::root_pitch(self : Instrument) -> @pitch.RootPitch {
  self.root
}

///|
/// Whether its sound follows the pitch of a note. A drum plays the same at any.
pub fn Instrument::is_pitched(self : Instrument) -> Bool {
  self.pitched
}

///|
/// What identifies `s("name")` in a pattern. Random choices follow it.
#internal(score_compilation)
pub fn Instrument::hit_content(self : Instrument) -> String {
  "hit:\{self.name}"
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
/// This instrument at the same slot, played by another patch.
#internal(sound_bank)
pub fn Instrument::played_by(
  self : Instrument,
  controls~ : ReadOnlyArray[ControlSpec],
  pitched~ : Bool,
) -> Instrument {
  { ..self, controls: controls_of(self.slot, controls), pitched, }
}
