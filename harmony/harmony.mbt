///|
/// A pitch class: a semitone above C within one octave, 0 to 11.
/// Spelling is the notation's concern, so C# and Db are the same pitch class.
#derive(Eq, Debug)
pub struct PitchClass {
  priv semitone : Int32
}

///|
/// Any integer names a pitch class: 12 is C again and -1 is B.
pub fn PitchClass::PitchClass(semitone : Int32) -> PitchClass {
  { semitone: (semitone % 12 + 12) % 12, }
}

///|
pub fn PitchClass::semitone(self : PitchClass) -> Int32 {
  self.semitone
}

///|
pub fn PitchClass::transpose(
  self : PitchClass,
  semitones : Int32,
) -> PitchClass {
  PitchClass(self.semitone + semitones)
}

///|
/// The chord qualities moondsp names. Each is the single source of its
/// intervals, so notation and structural construction agree.
#derive(Eq, Debug)
pub(all) enum ChordQuality {
  Major
  Minor
  Diminished
  Augmented
  Sus2
  Sus4
  Major6
  Minor6
  Dominant7
  Major7
  Minor7
  MinorMajor7
  HalfDiminished7
  Diminished7
  Augmented7
  Dominant7Sus4
  Add9
  Dominant9
  Major9
  Minor9
}

///|
/// Semitones above the root, ascending; ninths sit above the octave.
pub fn ChordQuality::intervals(self : ChordQuality) -> Array[Int32] {
  match self {
    Major => [0, 4, 7]
    Minor => [0, 3, 7]
    Diminished => [0, 3, 6]
    Augmented => [0, 4, 8]
    Sus2 => [0, 2, 7]
    Sus4 => [0, 5, 7]
    Major6 => [0, 4, 7, 9]
    Minor6 => [0, 3, 7, 9]
    Dominant7 => [0, 4, 7, 10]
    Major7 => [0, 4, 7, 11]
    Minor7 => [0, 3, 7, 10]
    MinorMajor7 => [0, 3, 7, 11]
    HalfDiminished7 => [0, 3, 6, 10]
    Diminished7 => [0, 3, 6, 9]
    Augmented7 => [0, 4, 8, 10]
    Dominant7Sus4 => [0, 5, 7, 10]
    Add9 => [0, 4, 7, 14]
    Dominant9 => [0, 4, 7, 10, 14]
    Major9 => [0, 4, 7, 11, 14]
    Minor9 => [0, 3, 7, 10, 14]
  }
}

///|
/// A chord's harmonic identity: which pitch classes sound, not where.
#derive(Eq, Debug)
pub struct Chord {
  root : PitchClass
  quality : ChordQuality
}

///|
pub fn Chord::Chord(root : PitchClass, quality : ChordQuality) -> Chord {
  { root, quality, }
}

///|
/// The chord's pitch classes in interval order, starting with the root.
pub fn Chord::pitch_classes(self : Chord) -> Array[PitchClass] {
  self.quality.intervals().map(interval => self.root.transpose(interval))
}

///|
pub fn Chord::transpose(self : Chord, semitones : Int32) -> Chord {
  { ..self, root: self.root.transpose(semitones), }
}

///|
/// Natural minor is the major scale started from its sixth degree.
#derive(Eq, Debug)
pub(all) enum Mode {
  Major
  Minor
}

///|
#derive(Eq, Debug)
pub struct Key {
  tonic : PitchClass
  mode : Mode
}

///|
pub fn Key::Key(tonic : PitchClass, mode : Mode) -> Key {
  { tonic, mode, }
}

///|
let major_scale : Array[Int32] = [0, 2, 4, 5, 7, 9, 11]

///|
let major_triads : Array[ChordQuality] = [
  Major,
  Minor,
  Minor,
  Major,
  Major,
  Minor,
  Diminished,
]

///|
let major_sevenths : Array[ChordQuality] = [
  Major7,
  Minor7,
  Minor7,
  Major7,
  Dominant7,
  Minor7,
  HalfDiminished7,
]

///|
fn Key::diatonic(
  self : Key,
  degree : Int32,
  qualities : Array[ChordQuality],
) -> Chord? {
  guard degree >= 1 && degree <= 7 else { return None }
  let (major_tonic, rotation) = match self.mode {
    Major => (self.tonic, 0)
    Minor => (self.tonic.transpose(3), 5)
  }
  let step = (degree - 1 + rotation) % 7
  Some(Chord(major_tonic.transpose(major_scale[step]), qualities[step]))
}

///|
/// The triad on a scale degree, 1 to 7.
pub fn Key::triad(self : Key, degree : Int32) -> Chord? {
  self.diatonic(degree, major_triads)
}

///|
/// The seventh chord on a scale degree, 1 to 7.
pub fn Key::seventh(self : Key, degree : Int32) -> Chord? {
  self.diatonic(degree, major_sevenths)
}

///|
/// Actual pitches to play: strictly ascending MIDI notes from 0 to 127.
/// A voicing does not remember which chord it came from.
#derive(Eq, Debug)
pub struct Voicing {
  priv pitches : Array[Int32]
}

///|
/// Pitches that are empty, out of 0 to 127, or not strictly ascending.
#derive(Debug)
pub(all) suberror InvalidVoicing

///|
pub fn Voicing::Voicing(pitches : Array[Int32]) -> Voicing raise InvalidVoicing {
  guard pitches is [first, ..] &&
    first >= 0 &&
    pitches[pitches.length() - 1] <= 127 else {
    raise InvalidVoicing
  }
  for i in 1..<pitches.length() {
    guard pitches[i - 1] < pitches[i] else { raise InvalidVoicing }
  }
  { pitches: pitches.copy(), }
}

///|
pub fn Voicing::pitches(self : Voicing) -> Array[Int32] {
  self.pitches.copy()
}

///|
/// Voices the quality upward from a root MIDI pitch.
pub fn ChordQuality::voice(
  self : ChordQuality,
  root : Int32,
) -> Voicing raise InvalidVoicing {
  Voicing(self.intervals().map(interval => root + interval))
}

///|
/// Voices the chord upward from its root in a MIDI octave, where octave -1
/// starts at MIDI 0 and C4 is 60.
pub fn Chord::root_position(
  self : Chord,
  octave : Int32,
) -> Voicing raise InvalidVoicing {
  self.quality.voice((octave + 1) * 12 + self.root.semitone())
}
