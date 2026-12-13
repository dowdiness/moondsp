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
  Diminished7
  Dominant7Sus4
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
#derive(Eq, Debug)
priv enum ThirdSlot {
  Major3
  Minor3
  Sus2
  Sus4
  Omitted
}

///|
#derive(Eq, Debug)
priv enum FifthSlot {
  Perfect5
  Flat5
  Sharp5
  Omitted
}

///|
#derive(Eq, Debug)
priv enum NinthSlot {
  Absent
  ImplicitNatural
  ExplicitNatural
  Flat
  Sharp
  FlatAndSharp
}

///|
#derive(Eq, Debug)
priv enum EleventhSlot {
  Absent
  Natural
  Sharp
}

///|
#derive(Eq, Debug)
priv enum ThirteenthSlot {
  Absent
  Natural
  Flat
}

///|
/// Degree-slot representation of a chord's upper structure above its root (`0`).
/// Single source of truth for base qualities, modifier transitions, and
/// interval realization.
#derive(Eq, Debug)
priv struct ChordSlots {
  add2 : Bool
  third : ThirdSlot
  add4 : Bool
  fifth : FifthSlot
  seventh : Int32?
  ninth : NinthSlot
  eleventh : EleventhSlot
  thirteenth : ThirteenthSlot
}

///|
fn ChordSlots::new(
  third : ThirdSlot,
  fifth~ : FifthSlot = Perfect5,
  seventh? : Int32,
  ninth~ : NinthSlot = Absent,
  eleventh~ : EleventhSlot = Absent,
  thirteenth~ : ThirteenthSlot = Absent,
) -> ChordSlots {
  {
    add2: false,
    third,
    add4: false,
    fifth,
    seventh,
    ninth,
    eleventh,
    thirteenth,
  }
}

///|
fn ChordSlots::from_quality(quality : ChordQuality) -> ChordSlots {
  match quality {
    Major => ChordSlots::new(Major3)
    Minor => ChordSlots::new(Minor3)
    Diminished => ChordSlots::new(Minor3, fifth=Flat5)
    Augmented => ChordSlots::new(Major3, fifth=Sharp5)
    Sus2 => ChordSlots::new(Sus2)
    Sus4 => ChordSlots::new(Sus4)
    Major6 => ChordSlots::new(Major3, seventh=9)
    Minor6 => ChordSlots::new(Minor3, seventh=9)
    Dominant7 => ChordSlots::new(Major3, seventh=10)
    Major7 => ChordSlots::new(Major3, seventh=11)
    Minor7 => ChordSlots::new(Minor3, seventh=10)
    MinorMajor7 => ChordSlots::new(Minor3, seventh=11)
    Diminished7 => ChordSlots::new(Minor3, fifth=Flat5, seventh=9)
    Dominant7Sus4 => ChordSlots::new(Sus4, seventh=10)
    Dominant9 => ChordSlots::new(Major3, seventh=10, ninth=ExplicitNatural)
    Major9 => ChordSlots::new(Major3, seventh=11, ninth=ExplicitNatural)
    Minor9 => ChordSlots::new(Minor3, seventh=10, ninth=ExplicitNatural)
    MinorMajor9 => ChordSlots::new(Minor3, seventh=11, ninth=ExplicitNatural)
    Dominant11 =>
      ChordSlots::new(
        Major3,
        seventh=10,
        ninth=ImplicitNatural,
        eleventh=Natural,
      )
    Major11 =>
      ChordSlots::new(
        Major3,
        seventh=11,
        ninth=ImplicitNatural,
        eleventh=Natural,
      )
    Minor11 =>
      ChordSlots::new(
        Minor3,
        seventh=10,
        ninth=ImplicitNatural,
        eleventh=Natural,
      )
    Dominant13 =>
      ChordSlots::new(
        Major3,
        seventh=10,
        ninth=ImplicitNatural,
        thirteenth=Natural,
      )
    Major13 =>
      ChordSlots::new(
        Major3,
        seventh=11,
        ninth=ImplicitNatural,
        thirteenth=Natural,
      )
    Minor13 =>
      ChordSlots::new(
        Minor3,
        seventh=10,
        ninth=ImplicitNatural,
        thirteenth=Natural,
      )
  }
}

///|
fn ChordSlots::apply(
  self : ChordSlots,
  modifier : ChordModifier,
) -> ChordSlots raise InvalidChord {
  match modifier {
    Alter(Flat5) =>
      match self.fifth {
        Perfect5 => { ..self, fifth: Flat5, }
        Flat5 | Sharp5 | Omitted => raise ConflictingModifier(modifier)
      }
    Alter(Sharp5) =>
      match self.fifth {
        Perfect5 => { ..self, fifth: Sharp5, }
        Flat5 | Sharp5 | Omitted => raise ConflictingModifier(modifier)
      }
    Alter(Flat9) =>
      match self.ninth {
        Absent | ImplicitNatural => { ..self, ninth: Flat, }
        Sharp => { ..self, ninth: FlatAndSharp, }
        ExplicitNatural | Flat | FlatAndSharp =>
          raise ConflictingModifier(modifier)
      }
    Alter(Sharp9) =>
      match self.ninth {
        Absent | ImplicitNatural => { ..self, ninth: Sharp, }
        Flat => { ..self, ninth: FlatAndSharp, }
        ExplicitNatural | Sharp | FlatAndSharp =>
          raise ConflictingModifier(modifier)
      }
    Alter(Sharp11) =>
      match self.eleventh {
        Absent => { ..self, eleventh: Sharp, }
        Natural | Sharp => raise ConflictingModifier(modifier)
      }
    Alter(Flat13) =>
      match self.thirteenth {
        Absent => { ..self, thirteenth: Flat, }
        Natural | Flat => raise ConflictingModifier(modifier)
      }
    Add(Add2) => { ..self, add2: true, }
    Add(Add4) => { ..self, add4: true, }
    Add(Add9) =>
      match self.ninth {
        Absent => { ..self, ninth: ExplicitNatural, }
        ImplicitNatural | ExplicitNatural | Flat | Sharp | FlatAndSharp =>
          raise ConflictingModifier(modifier)
      }
    Add(Add11) =>
      match self.eleventh {
        Absent => { ..self, eleventh: Natural, }
        Natural | Sharp => raise ConflictingModifier(modifier)
      }
    Add(Add13) =>
      match self.thirteenth {
        Absent => { ..self, thirteenth: Natural, }
        Natural | Flat => raise ConflictingModifier(modifier)
      }
    Omit(No3) =>
      match self.third {
        Major3 | Minor3 => { ..self, third: Omitted, }
        Sus2 | Sus4 | Omitted => raise MissingOmittedTone(No3)
      }
    Omit(No5) =>
      match self.fifth {
        Perfect5 => { ..self, fifth: Omitted, }
        Flat5 | Sharp5 => raise ConflictingModifier(modifier)
        Omitted => raise MissingOmittedTone(No5)
      }
  }
}

///|
fn ChordSlots::intervals(self : ChordSlots) -> Array[Int32] {
  let intervals : Array[Int32] = [0]
  if self.add2 {
    intervals.push(2)
  }
  match self.third {
    Sus2 => intervals.push(2)
    Minor3 => intervals.push(3)
    Major3 => intervals.push(4)
    Sus4 => intervals.push(5)
    Omitted => ()
  }
  if self.add4 {
    intervals.push(5)
  }
  match self.fifth {
    Flat5 => intervals.push(6)
    Perfect5 => intervals.push(7)
    Sharp5 => intervals.push(8)
    Omitted => ()
  }
  if self.seventh is Some(s) {
    intervals.push(s)
  }
  match self.ninth {
    Absent => ()
    ImplicitNatural | ExplicitNatural => intervals.push(14)
    Flat => intervals.push(13)
    Sharp => intervals.push(15)
    FlatAndSharp => {
      intervals.push(13)
      intervals.push(15)
    }
  }
  match self.eleventh {
    Absent => ()
    Natural => intervals.push(17)
    Sharp => intervals.push(18)
  }
  match self.thirteenth {
    Absent => ()
    Flat => intervals.push(20)
    Natural => intervals.push(21)
  }
  intervals
}

///|
fn ChordSlots::resolve(
  quality : ChordQuality,
  modifiers : ArrayView[ChordModifier],
) -> ChordSlots raise InvalidChord {
  let seen : Array[ChordModifier] = []
  let mut slots = ChordSlots::from_quality(quality)
  for modifier in modifiers {
    if seen.contains(modifier) {
      raise DuplicateModifier(modifier)
    }
    seen.push(modifier)
    slots = slots.apply(modifier)
  }
  let mut seen_pcs = 0U
  for interval in slots.intervals() {
    let pc = (interval % 12 + 12) % 12
    let bit = 1U << pc
    if (seen_pcs & bit) != 0U {
      raise DuplicatePitchClass(pc)
    }
    seen_pcs = seen_pcs | bit
  }
  slots
}

///|
/// Semitones above the root, ascending; ninths, elevenths and thirteenths sit
/// above the octave. Thirteenth qualities omit the natural eleventh by default.
pub fn ChordQuality::intervals(self : ChordQuality) -> Array[Int32] {
  ChordSlots::from_quality(self).intervals()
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
  priv slots : ChordSlots
  bass : PitchClass?
}

///|
pub fn Chord::Chord(root : PitchClass, quality : ChordQuality) -> Chord {
  {
    root,
    quality,
    modifiers: [],
    slots: ChordSlots::from_quality(quality),
    bass: None,
  }
}

///|
/// Construct a chord with validated modifiers and an optional slash bass.
/// Modifiers are stored in canonical order so `G7b9#5` and `G7#5b9` denote the
/// same harmonic identity.
pub fn Chord::new(
  root : PitchClass,
  quality : ChordQuality,
  modifiers~ : ArrayView[ChordModifier] = [],
  bass? : PitchClass,
) -> Chord raise InvalidChord {
  let slots = ChordSlots::resolve(quality, modifiers)
  let sorted = modifiers.to_owned()
  sorted.sort()
  { root, quality, modifiers: sorted, slots, bass, }
}

///|
pub fn Chord::modifiers(self : Chord) -> Array[ChordModifier] {
  self.modifiers.copy()
}

///|
/// Semitones above the root for the chord's upper structure (excluding any
/// slash bass placed below the root), ascending.
pub fn Chord::intervals(self : Chord) -> Array[Int32] {
  self.slots.intervals()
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
let major_scale : ReadOnlyArray[Int32] = [0, 2, 4, 5, 7, 9, 11]

///|
let half_dim_slots : ChordSlots = ChordSlots::new(
  Minor3,
  fifth=Flat5,
  seventh=10,
)

///|
let major_triads : ReadOnlyArray[(ChordQuality, ChordSlots?)] = [
  (Major, None),
  (Minor, None),
  (Minor, None),
  (Major, None),
  (Major, None),
  (Minor, None),
  (Diminished, None),
]

///|
let major_sevenths : ReadOnlyArray[(ChordQuality, ChordSlots?)] = [
  (Major7, None),
  (Minor7, None),
  (Minor7, None),
  (Major7, None),
  (Dominant7, None),
  (Minor7, None),
  (Minor7, Some(half_dim_slots)),
]

///|
fn Key::diatonic(
  self : Key,
  degree : Int32,
  specs : ReadOnlyArray[(ChordQuality, ChordSlots?)],
) -> Chord? {
  guard degree >= 1 && degree <= 7 else { return None }
  let (major_tonic, rotation) = match self.mode {
    Major => (self.tonic, 0)
    Minor => (self.tonic.transpose(3), 5)
  }
  let step = (degree - 1 + rotation) % 7
  let root = major_tonic.transpose(major_scale[step])
  let (quality, custom_slots) = specs[step]
  match custom_slots {
    None => Some(Chord(root, quality))
    Some(slots) =>
      Some({ root, quality, modifiers: [Alter(Flat5)], slots, bass: None, })
  }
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
