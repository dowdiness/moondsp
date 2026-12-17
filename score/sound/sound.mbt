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
/// A built-in pitched instrument, chosen with `.s("name")` or constructed
/// directly by hosts.
#derive(Eq, Debug)
pub(all) enum Instrument {
  Triangle
  Bass
  Pad
  Pluck
  Sawtooth
}

///|
pub extend Instrument with Eq::{not_equal, equal}

///|
pub extend Instrument with Debug::{to_repr}

///|
/// Every instrument, the default first, so a host can give each one a voice
/// pool. Blackbox tests check completeness, as for `Drum::all`.
pub fn Instrument::all() -> Array[Instrument] {
  [Triangle, Bass, Pad, Pluck, Sawtooth]
}

///|
/// The instrument a note plays without `.s`.
pub fn Instrument::default() -> Instrument {
  Triangle
}

///|
pub fn Instrument::name(self : Instrument) -> String {
  match self {
    Triangle => "triangle"
    Bass => "bass"
    Pad => "pad"
    Pluck => "pluck"
    Sawtooth => "sawtooth"
  }
}

///|
/// What the instrument plays, for people choosing one.
pub fn Instrument::description(self : Instrument) -> String {
  match self {
    Triangle => "soft triangle tone"
    Bass => "bass line"
    Pad => "slow-swelling pad"
    Pluck => "short plucked note"
    Sawtooth => "bright sawtooth lead"
  }
}

///|
pub fn Instrument::parse(name : String) -> Instrument? {
  Instrument::all().iter().find_first(instrument => instrument.name() == name)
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
