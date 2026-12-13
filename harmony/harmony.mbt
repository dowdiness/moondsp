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
/// The base chord qualities moondsp names. Each is the single source of its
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
  MinorMajor9
  Dominant11
  Major11
  Minor11
  Dominant13
  Major13
  Minor13
}

///|
/// Semitones above the root, ascending; ninths, elevenths and thirteenths sit
/// above the octave. Thirteenth qualities omit the natural eleventh by default.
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
    MinorMajor9 => [0, 3, 7, 11, 14]
    Dominant11 => [0, 4, 7, 10, 14, 17]
    Major11 => [0, 4, 7, 11, 14, 17]
    Minor11 => [0, 3, 7, 10, 14, 17]
    Dominant13 => [0, 4, 7, 10, 14, 21]
    Major13 => [0, 4, 7, 11, 14, 21]
    Minor13 => [0, 3, 7, 10, 14, 21]
  }
}

///|
/// A chromatic alteration applied to a chord degree.
#derive(Eq, Compare, Debug)
pub(all) enum Alteration {
  Flat5
  Sharp5
  Flat9
  Sharp9
  Sharp11
  Flat13
}

///|
/// An added tone above the base chord quality (without implying lower
/// extensions such as a seventh).
#derive(Eq, Compare, Debug)
pub(all) enum Addition {
  Add2
  Add4
  Add9
  Add11
  Add13
}

///|
/// A chord tone omitted from the base chord quality.
#derive(Eq, Compare, Debug)
pub(all) enum Omission {
  No3
  No5
}

///|
/// A compositional modification to a base chord quality.
#derive(Eq, Compare, Debug)
pub(all) enum ChordModifier {
  Alter(Alteration)
  Add(Addition)
  Omit(Omission)
}

///|
/// Why a chord's modifiers cannot be combined cleanly with its base quality.
#derive(Eq, Debug)
pub(all) suberror InvalidChord {
  /// The same modifier was specified more than once.
  DuplicateModifier(ChordModifier)
  /// A modifier contradicts the base quality or another modifier.
  ConflictingModifier(ChordModifier)
  /// An omitted tone does not exist in the base quality.
  MissingOmittedTone(Omission)
  /// Two chord tones resolve to the same pitch class.
  DuplicatePitchClass(Int32)
}

///|
fn remove_first(values : Array[Int32], target : Int32) -> Bool {
  for i in 0..<values.length() {
    if values[i] == target {
      ignore(values.remove(i))
      return true
    }
  }
  false
}

///|
fn resolve_intervals(
  quality : ChordQuality,
  modifiers : Array[ChordModifier],
) -> Array[Int32] raise InvalidChord {
  let intervals = quality.intervals()
  let has_explicit_5th_alt = match quality {
    Diminished | Augmented | HalfDiminished7 | Diminished7 | Augmented7 => true
    _ => false
  }
  let has_explicit_9th = match quality {
    Add9 | Dominant9 | Major9 | Minor9 | MinorMajor9 => true
    _ => false
  }
  let has_implicit_9th = match quality {
    Dominant11 | Major11 | Minor11 | Dominant13 | Major13 | Minor13 => true
    _ => false
  }
  let has_explicit_11th = match quality {
    Dominant11 | Major11 | Minor11 => true
    _ => false
  }
  let has_explicit_13th = match quality {
    Dominant13 | Major13 | Minor13 => true
    _ => false
  }
  let mut altered_5th = false
  let mut omitted_5th = false
  let mut added_9 = false
  let mut altered_9 = false
  let mut added_11 = false
  let mut altered_11 = false
  let mut added_13 = false
  let mut altered_13 = false
  let seen : Array[ChordModifier] = []
  for modifier in modifiers {
    if seen.contains(modifier) {
      raise DuplicateModifier(modifier)
    }
    seen.push(modifier)
    match modifier {
      Alter(Flat5) => {
        if has_explicit_5th_alt || altered_5th || omitted_5th {
          raise ConflictingModifier(modifier)
        }
        guard remove_first(intervals, 7) else {
          raise ConflictingModifier(modifier)
        }
        intervals.push(6)
        altered_5th = true
      }
      Alter(Sharp5) => {
        if has_explicit_5th_alt || altered_5th || omitted_5th {
          raise ConflictingModifier(modifier)
        }
        guard remove_first(intervals, 7) else {
          raise ConflictingModifier(modifier)
        }
        intervals.push(8)
        altered_5th = true
      }
      Alter(Flat9) => {
        if has_explicit_9th || added_9 {
          raise ConflictingModifier(modifier)
        }
        if has_implicit_9th {
          ignore(remove_first(intervals, 14))
        }
        intervals.push(13)
        altered_9 = true
      }
      Alter(Sharp9) => {
        if has_explicit_9th || added_9 {
          raise ConflictingModifier(modifier)
        }
        if has_implicit_9th {
          ignore(remove_first(intervals, 14))
        }
        intervals.push(15)
        altered_9 = true
      }
      Alter(Sharp11) => {
        if has_explicit_11th || added_11 {
          raise ConflictingModifier(modifier)
        }
        intervals.push(18)
        altered_11 = true
      }
      Alter(Flat13) => {
        if has_explicit_13th || added_13 {
          raise ConflictingModifier(modifier)
        }
        intervals.push(20)
        altered_13 = true
      }
      Add(Add2) => intervals.push(2)
      Add(Add4) => intervals.push(5)
      Add(Add9) => {
        if has_explicit_9th || has_implicit_9th || altered_9 {
          raise ConflictingModifier(modifier)
        }
        intervals.push(14)
        added_9 = true
      }
      Add(Add11) => {
        if has_explicit_11th || altered_11 {
          raise ConflictingModifier(modifier)
        }
        intervals.push(17)
        added_11 = true
      }
      Add(Add13) => {
        if has_explicit_13th || altered_13 {
          raise ConflictingModifier(modifier)
        }
        intervals.push(21)
        added_13 = true
      }
      Omit(No3) => {
        let removed = remove_first(intervals, 3) || remove_first(intervals, 4)
        if !removed {
          raise MissingOmittedTone(No3)
        }
      }
      Omit(No5) => {
        if has_explicit_5th_alt || altered_5th {
          raise ConflictingModifier(modifier)
        }
        if !remove_first(intervals, 7) {
          raise MissingOmittedTone(No5)
        }
        omitted_5th = true
      }
    }
  }
  intervals.sort()
  let seen_pcs = Array::make(12, false)
  for interval in intervals {
    let pc = (interval % 12 + 12) % 12
    if seen_pcs[pc] {
      raise DuplicatePitchClass(pc)
    }
    seen_pcs[pc] = true
  }
  intervals
}

///|
/// A chord's harmonic identity: its root, base quality, compositional
/// modifiers, and optional slash bass pitch class (which need not be a chord
/// tone). It has no octave.
#derive(Eq, Debug)
pub struct Chord {
  root : PitchClass
  quality : ChordQuality
  priv modifiers : Array[ChordModifier]
  bass : PitchClass?
}

///|
pub fn Chord::Chord(root : PitchClass, quality : ChordQuality) -> Chord {
  { root, quality, modifiers: [], bass: None, }
}

///|
/// Construct a chord with validated modifiers and an optional slash bass.
/// Modifiers are stored in canonical order so `G7b9#5` and `G7#5b9` denote the
/// same harmonic identity.
pub fn Chord::new(
  root : PitchClass,
  quality : ChordQuality,
  modifiers~ : Array[ChordModifier] = [],
  bass? : PitchClass,
) -> Chord raise InvalidChord {
  ignore(resolve_intervals(quality, modifiers))
  let normalized = modifiers.copy()
  normalized.sort()
  { root, quality, modifiers: normalized, bass, }
}

///|
pub fn Chord::modifiers(self : Chord) -> Array[ChordModifier] {
  self.modifiers.copy()
}

///|
/// Semitones above the root for the chord's upper structure (excluding any
/// slash bass placed below the root), ascending.
pub fn Chord::intervals(self : Chord) -> Array[Int32] {
  resolve_intervals(self.quality, self.modifiers) catch {
    // Validated at construction time.
    _ => self.quality.intervals()
  }
}

///|
/// The chord's unique pitch classes in interval order starting with the root,
/// followed by any non-chord-tone slash bass.
pub fn Chord::pitch_classes(self : Chord) -> Array[PitchClass] {
  let pcs = self.intervals().map(interval => self.root.transpose(interval))
  if self.bass is Some(bass_pc) && !pcs.contains(bass_pc) {
    pcs.push(bass_pc)
  }
  pcs
}

///|
pub fn Chord::transpose(self : Chord, semitones : Int32) -> Chord {
  {
    ..self,
    root: self.root.transpose(semitones),
    bass: self.bass.map(bass_pc => bass_pc.transpose(semitones)),
  }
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
/// Actual pitches to play. A voicing does not remember which chord it came
/// from.
#derive(Eq, Debug)
pub struct Voicing {
  priv pitches : Array[@pitch.MidiNote]
}

///|
#derive(Debug)
pub(all) suberror InvalidVoicing

///|
pub fn Voicing::Voicing(
  pitches : Array[@pitch.MidiNote],
) -> Voicing raise InvalidVoicing {
  guard pitches is [_, ..] else { raise InvalidVoicing }
  for i in 1..<pitches.length() {
    guard pitches[i - 1] < pitches[i] else { raise InvalidVoicing }
  }
  { pitches: pitches.copy(), }
}

///|
pub fn Voicing::pitches(self : Voicing) -> Array[@pitch.MidiNote] {
  self.pitches.copy()
}

///|
pub fn ChordQuality::voice(
  self : ChordQuality,
  root : @pitch.MidiNote,
) -> Voicing raise InvalidVoicing {
  Voicing(
    self
    .intervals()
    .map(interval => {
      @pitch.MidiNote(root.number() + interval) catch {
        _ => raise InvalidVoicing
      }
    }),
  )
}

///|
/// Voice the chord upward from `root`. When the chord carries a slash bass
/// different from its root, the bass is placed at the highest MIDI pitch of
/// that pitch class strictly below `root`.
pub fn Chord::voice(
  self : Chord,
  root : @pitch.MidiNote,
) -> Voicing raise InvalidVoicing {
  guard PitchClass(root.number()) == self.root else { raise InvalidVoicing }
  let pitches : Array[@pitch.MidiNote] = []
  if self.bass is Some(bass_pc) && bass_pc != self.root {
    let diff = (self.root.semitone() - bass_pc.semitone() + 12) % 12
    let bass_note = @pitch.MidiNote(root.number() - diff) catch {
      _ => raise InvalidVoicing
    }
    pitches.push(bass_note)
  }
  for interval in self.intervals() {
    let note = @pitch.MidiNote(root.number() + interval) catch {
      _ => raise InvalidVoicing
    }
    pitches.push(note)
  }
  Voicing(pitches)
}

///|
pub fn Chord::root_position(
  self : Chord,
  octave : Int32,
) -> Voicing raise InvalidVoicing {
  let root = @pitch.MidiNote((octave + 1) * 12 + self.root.semitone()) catch {
    _ => raise InvalidVoicing
  }
  self.voice(root)
}
