///|
/// Maximum total instruments (built-in + host-defined) in one catalog.
/// Together with 1 sampler pool, fits cleanly in a 64-bit follower mask
/// (62 <= 63).
pub const INSTRUMENT_ENTRIES : Int32 = 61

///|
/// Everything a score can play by name: a drum, a synth, a host's own
/// instrument or a sample. Only a catalog issues one, and its slot belongs to
/// that catalog. The rest, such as the controls of an instrument or the
/// waveform of a sample, is in the entry of the catalog.
#derive(Eq, Debug)
pub struct Sound {
  /// Character codes, so that a recording staged on the audio thread takes a
  /// new name in place, without allocating.
  priv codes : Array[Int32]
  /// The pitch it plays at where the score writes none (ADR-0050).
  mut root : @pitch.RootPitch
  kind : Kind
  /// Its place among the instruments or the samples of the catalog. A
  /// `SampleStore` holds the waveform of a sample under the same number.
  slot : Int32
}

///|
/// What makes the sound.
#derive(Eq, Debug)
pub enum Kind {
  /// A voice pool of its own.
  Instrument
  /// A waveform the shared sampler plays.
  Sample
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
fn root_of(midi : Double) -> @pitch.RootPitch {
  @pitch.RootPitch::assume_valid(midi)
}

///|
/// Where an instrument plays when neither the score nor its host says.
let default_root : @pitch.RootPitch = root_of(60.0)

///|
fn built_in_instrument(
  slot : Int32,
  name : String,
  root~ : @pitch.RootPitch = default_root,
) -> Sound {
  { codes: name_codes(name), root, kind: Instrument, slot, }
}

///|
pub let kick : Sound = built_in_instrument(0, "bd")

///|
pub let snare : Sound = built_in_instrument(1, "sd")

///|
pub let clap : Sound = built_in_instrument(2, "cp")

///|
pub let closed_hat : Sound = built_in_instrument(3, "hh")

///|
pub let open_hat : Sound = built_in_instrument(4, "oh")

///|
pub let triangle : Sound = built_in_instrument(5, "triangle")

///|
pub let bass : Sound = built_in_instrument(6, "bass", root=root_of(36.0))

///|
pub let pad : Sound = built_in_instrument(7, "pad")

///|
pub let pluck : Sound = built_in_instrument(8, "pluck")

///|
pub let sawtooth : Sound = built_in_instrument(9, "sawtooth")

///|
/// What a note plays where the score chooses no sound.
pub let default_sound : Sound = triangle

///|
fn undeclared(sound : Sound, description : String) -> Instrument {
  { sound, description: Some(description), controls: [], }
}

///|
/// Every built-in instrument in slot order, before a bank gives it a patch.
let built_in_instruments : ReadOnlyArray[Instrument] = [
  undeclared(kick, "kick drum"),
  undeclared(snare, "snare drum"),
  undeclared(clap, "hand clap"),
  undeclared(closed_hat, "closed hi-hat"),
  undeclared(open_hat, "open hi-hat"),
  undeclared(triangle, "soft triangle tone"),
  undeclared(bass, "bass line"),
  undeclared(pad, "slow-swelling pad"),
  undeclared(pluck, "short plucked note"),
  undeclared(sawtooth, "bright sawtooth lead"),
  undeclared(built_in_instrument(10, "epiano"), "electric piano"),
  undeclared(built_in_instrument(11, "organ"), "drawbar organ"),
  undeclared(built_in_instrument(12, "marimba"), "wooden bars"),
  undeclared(built_in_instrument(13, "bell"), "bright bell that rings"),
  undeclared(built_in_instrument(14, "glass"), "struck glass"),
  undeclared(built_in_instrument(15, "harp"), "plucked string that rings"),
  undeclared(built_in_instrument(16, "strings"), "slow string section"),
  undeclared(built_in_instrument(17, "brass"), "brass section"),
  undeclared(built_in_instrument(18, "flute"), "breathy flute"),
  undeclared(built_in_instrument(19, "lead"), "bright square lead"),
  undeclared(
    built_in_instrument(20, "sub", root=root_of(36.0)),
    "deep, pure bass",
  ),
  undeclared(
    built_in_instrument(21, "acid", root=root_of(36.0)),
    "squelching bass",
  ),
  undeclared(
    built_in_instrument(22, "boom", root=root_of(36.0)),
    "long, deep kick that plays notes",
  ),
  undeclared(
    built_in_instrument(23, "tom", root=root_of(45.0)),
    "tom drum that plays notes",
  ),
  undeclared(built_in_instrument(24, "rim"), "rim shot"),
  undeclared(built_in_instrument(25, "cowbell"), "cowbell"),
  undeclared(built_in_instrument(26, "shaker"), "shaker"),
  undeclared(built_in_instrument(27, "crash"), "crash cymbal"),
]

///|
/// Every built-in instrument in slot order, so a host can give each one a voice.
pub let standard_instruments : ReadOnlyArray[Sound] = built_in_instruments.map(instrument => {
  instrument.sound
})

///|
fn built_in_sample(
  slot : Int32,
  name : String,
  midi : Double,
  description : String,
  waveform : SampleSource,
) -> Sample {
  {
    sound: { codes: name_codes(name), root: root_of(midi), kind: Sample, slot, },
    description: Some(description),
    waveform,
  }
}

///|
let standard_samples : Array[Sample] = [
  built_in_sample(0, "ping", 69, "decaying sine ping", Generated(Ping)),
  built_in_sample(1, "burst", 60, "short noise burst", Generated(Burst)),
  built_in_sample(2, "piano_c2", 36, "grand piano, C2", Recorded),
  built_in_sample(3, "piano_c4", 60, "grand piano, C4", Recorded),
  built_in_sample(4, "piano_c6", 84, "grand piano, C6", Recorded),
  built_in_sample(5, "upright_a4", 69, "upright piano, A4", Recorded),
  built_in_sample(6, "mbira_e3", 52, "mbira, E3", Recorded),
  built_in_sample(7, "mbira_b4", 71, "mbira, B4", Recorded),
  built_in_sample(8, "mbira_fs5", 78, "mbira, F#5", Recorded),
  built_in_sample(9, "kalimba_cs5", 73, "kalimba, C#5", Recorded),
  built_in_sample(10, "kalimba_g5", 79, "kalimba, G5", Recorded),
]

///|
fn recording(
  slot : Int32,
  codes : Array[Int32],
  root : @pitch.RootPitch,
) -> Sample {
  {
    sound: { codes, root, kind: Sample, slot, },
    description: None,
    waveform: Recorded,
  }
}

///|
pub fn Sound::name(self : Sound) -> String {
  let text = StringBuilder()
  for code in self.codes {
    if code.to_char() is Some(ch) {
      text.write_char(ch)
    }
  }
  text.to_string()
}

///|
/// One number for any sound of a catalog: an instrument's slot, or `-1 - slot`
/// for a sample. `Catalog::sound_at` reads it back.
#internal(score_compilation)
pub fn Sound::code(self : Sound) -> Int32 {
  match self.kind {
    Instrument => self.slot
    Sample => -1 - self.slot
  }
}

///|
/// A sound at a pitch, a MIDI note number: what one event of a score plays.
#derive(Eq, Debug)
pub(all) struct Note {
  sound : Sound
  pitch : Double
}

///|
/// At `pitch`, or at the root pitch of the sound.
pub fn Note::Note(sound : Sound, pitch? : Double) -> Note {
  { sound, pitch: pitch.unwrap_or(sound.root.midi()), }
}

///|
/// Describes the note for pattern content: equal content, equal note.
pub fn Note::content(self : Note) -> String {
  "note:\{self.sound.name()}:\{self.pitch}"
}
