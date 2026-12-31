///|
/// A pitch class: a semitone above C within one octave, 0 to 11.
/// Spelling is the notation's concern, so C# and Db are the same pitch class.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct PitchClass {
  semitone : Int32
}

///|
/// Any integer names a pitch class: 12 is C again and -1 is B.
pub fn PitchClass::PitchClass(semitone : Int32) -> PitchClass {
  { semitone: (semitone % 12 + 12) % 12, }
}

///|
/// The pitch class of a concrete MIDI note.
pub fn PitchClass::of_note(note : @pitch.MidiNote) -> PitchClass {
  PitchClass(note.number)
}

///|
/// Place this pitch class in `octave` (where C4 is MIDI 60 and C-1 is MIDI 0).
pub fn PitchClass::in_octave(
  self : PitchClass,
  octave : Int32,
) -> @pitch.MidiNote raise @pitch.InvalidMidiNote {
  @pitch.MidiNote((octave + 1) * 12 + self.semitone)
}

///|
pub fn PitchClass::transpose(
  self : PitchClass,
  interval : @pitch.Interval,
) -> PitchClass {
  PitchClass(self.semitone + interval.semitones)
}

///|
/// Ascending semitone distance in `0..11` from `self` up to `other`.
pub fn PitchClass::distance_up(
  self : PitchClass,
  other : PitchClass,
) -> @pitch.Interval {
  @pitch.Interval((other.semitone - self.semitone + 12) % 12)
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
  DuplicatePitchClass(PitchClass)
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
  seventh : @pitch.Interval?
  ninth : NinthSlot
  eleventh : EleventhSlot
  thirteenth : ThirteenthSlot
}

///|
fn ChordSlots::ChordSlots(
  third : ThirdSlot,
  fifth~ : FifthSlot = Perfect5,
  seventh? : @pitch.Interval,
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
  let dim7 = @pitch.Interval(9)
  let min7 = @pitch.Interval(10)
  let maj7 = @pitch.Interval(11)
  match quality {
    Major => ChordSlots(Major3)
    Minor => ChordSlots(Minor3)
    Diminished => ChordSlots(Minor3, fifth=Flat5)
    Augmented => ChordSlots(Major3, fifth=Sharp5)
    Sus2 => ChordSlots(Sus2)
    Sus4 => ChordSlots(Sus4)
    Major6 => ChordSlots(Major3, seventh=dim7)
    Minor6 => ChordSlots(Minor3, seventh=dim7)
    Dominant7 => ChordSlots(Major3, seventh=min7)
    Major7 => ChordSlots(Major3, seventh=maj7)
    Minor7 => ChordSlots(Minor3, seventh=min7)
    MinorMajor7 => ChordSlots(Minor3, seventh=maj7)
    Diminished7 => ChordSlots(Minor3, fifth=Flat5, seventh=dim7)
    Dominant7Sus4 => ChordSlots(Sus4, seventh=min7)
    Dominant9 => ChordSlots(Major3, seventh=min7, ninth=ExplicitNatural)
    Major9 => ChordSlots(Major3, seventh=maj7, ninth=ExplicitNatural)
    Minor9 => ChordSlots(Minor3, seventh=min7, ninth=ExplicitNatural)
    MinorMajor9 => ChordSlots(Minor3, seventh=maj7, ninth=ExplicitNatural)
    Dominant11 =>
      ChordSlots(Major3, seventh=min7, ninth=ImplicitNatural, eleventh=Natural)
    Major11 =>
      ChordSlots(Major3, seventh=maj7, ninth=ImplicitNatural, eleventh=Natural)
    Minor11 =>
      ChordSlots(Minor3, seventh=min7, ninth=ImplicitNatural, eleventh=Natural)
    Dominant13 =>
      ChordSlots(
        Major3,
        seventh=min7,
        ninth=ImplicitNatural,
        thirteenth=Natural,
      )
    Major13 =>
      ChordSlots(
        Major3,
        seventh=maj7,
        ninth=ImplicitNatural,
        thirteenth=Natural,
      )
    Minor13 =>
      ChordSlots(
        Minor3,
        seventh=min7,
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
fn ChordSlots::intervals(self : ChordSlots) -> Array[@pitch.Interval] {
  let intervals : Array[@pitch.Interval] = [@pitch.Interval(0)]
  if self.add2 {
    intervals.push(@pitch.Interval(2))
  }
  match self.third {
    Sus2 => intervals.push(@pitch.Interval(2))
    Minor3 => intervals.push(@pitch.Interval(3))
    Major3 => intervals.push(@pitch.Interval(4))
    Sus4 => intervals.push(@pitch.Interval(5))
    Omitted => ()
  }
  if self.add4 {
    intervals.push(@pitch.Interval(5))
  }
  match self.fifth {
    Flat5 => intervals.push(@pitch.Interval(6))
    Perfect5 => intervals.push(@pitch.Interval(7))
    Sharp5 => intervals.push(@pitch.Interval(8))
    Omitted => ()
  }
  if self.seventh is Some(s) {
    intervals.push(s)
  }
  match self.ninth {
    Absent => ()
    ImplicitNatural | ExplicitNatural => intervals.push(@pitch.Interval(14))
    Flat => intervals.push(@pitch.Interval(13))
    Sharp => intervals.push(@pitch.Interval(15))
    FlatAndSharp => {
      intervals.push(@pitch.Interval(13))
      intervals.push(@pitch.Interval(15))
    }
  }
  match self.eleventh {
    Absent => ()
    Natural => intervals.push(@pitch.Interval(17))
    Sharp => intervals.push(@pitch.Interval(18))
  }
  match self.thirteenth {
    Absent => ()
    Flat => intervals.push(@pitch.Interval(20))
    Natural => intervals.push(@pitch.Interval(21))
  }
  intervals
}

///|
fn ChordSlots::resolve(
  root : PitchClass,
  quality : ChordQuality,
  modifiers : ArrayView[ChordModifier],
) -> (ChordSlots, PitchSet) raise InvalidChord {
  let seen : Array[ChordModifier] = []
  let mut slots = ChordSlots::from_quality(quality)
  for modifier in modifiers {
    if seen.contains(modifier) {
      raise DuplicateModifier(modifier)
    }
    seen.push(modifier)
    slots = slots.apply(modifier)
  }
  let mut seen_pcs : PitchSet = Default::default()
  for interval in slots.intervals() {
    let pc = root.transpose(interval)
    if seen_pcs.contains(pc) {
      raise DuplicatePitchClass(pc)
    }
    seen_pcs = seen_pcs.insert(pc)
  }
  (slots, seen_pcs)
}

///|
/// Intervals above the root, ascending; ninths, elevenths and thirteenths sit
/// above the octave. Thirteenth qualities omit the natural eleventh by default.
pub fn ChordQuality::intervals(self : ChordQuality) -> Array[@pitch.Interval] {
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
  priv upper_pitch_set : PitchSet
  priv pitch_set : PitchSet
  bass : PitchClass?
}

///|
/// Construct a chord with validated modifiers and an optional slash bass.
/// Modifiers are stored in canonical order so `G7b9#5` and `G7#5b9` denote the
/// same harmonic identity.
pub fn Chord::Chord(
  root : PitchClass,
  quality : ChordQuality,
  modifiers~ : ArrayView[ChordModifier] = [],
  bass? : PitchClass,
) -> Chord raise InvalidChord {
  let (slots, upper_pcs) = ChordSlots::resolve(root, quality, modifiers)
  let pitch_set = match bass {
    Some(bass_pc) => upper_pcs.insert(bass_pc)
    None => upper_pcs
  }
  let sorted = modifiers.to_owned()
  sorted.sort()
  {
    root,
    quality,
    modifiers: sorted,
    slots,
    upper_pitch_set: upper_pcs,
    pitch_set,
    bass,
  }
}

///|
pub fn Chord::modifiers(self : Chord) -> Array[ChordModifier] {
  self.modifiers.copy()
}

///|
/// Intervals above the root for the chord's upper structure (excluding any
/// slash bass placed below the root), ascending.
pub fn Chord::intervals(self : Chord) -> Array[@pitch.Interval] {
  self.slots.intervals()
}

///|
/// The set of pitch classes in this chord, including any slash bass.
pub fn Chord::pitch_set(self : Chord) -> PitchSet {
  self.pitch_set
}

///|
pub fn Chord::transpose(self : Chord, interval : @pitch.Interval) -> Chord {
  {
    ..self,
    root: self.root.transpose(interval),
    upper_pitch_set: self.upper_pitch_set.transpose(interval),
    pitch_set: self.pitch_set.transpose(interval),
    bass: self.bass.map(bass_pc => bass_pc.transpose(interval)),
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
#valtype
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
let major_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(4),
  @pitch.Interval(5),
  @pitch.Interval(7),
  @pitch.Interval(9),
  @pitch.Interval(11),
]

///|
let major_triads : ReadOnlyArray[(ChordQuality, ReadOnlyArray[ChordModifier])] = [
  (Major, []),
  (Minor, []),
  (Minor, []),
  (Major, []),
  (Major, []),
  (Minor, []),
  (Diminished, []),
]

///|
let major_sevenths : ReadOnlyArray[(ChordQuality, ReadOnlyArray[ChordModifier])] = [
  (Major7, []),
  (Minor7, []),
  (Minor7, []),
  (Major7, []),
  (Dominant7, []),
  (Minor7, []),
  (Minor7, [Alter(Flat5)]),
]

///|
fn Key::diatonic(
  self : Key,
  degree : Int32,
  specs : ReadOnlyArray[(ChordQuality, ReadOnlyArray[ChordModifier])],
) -> Chord? {
  guard degree >= 1 && degree <= 7 else { return None }
  let (major_tonic, rotation) = match self.mode {
    Major => (self.tonic, 0)
    Minor => (self.tonic.transpose(@pitch.Interval(3)), 5)
  }
  let step = (degree - 1 + rotation) % 7
  let root = major_tonic.transpose(major_scale[step])
  let (quality, modifiers) = specs[step]
  Some(try! Chord(root, quality, modifiers~))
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
struct Voicing {
  pitches : Array[@pitch.MidiNote]
}

///|
#derive(Debug)
pub(all) suberror InvalidVoicing

///|
pub fn Voicing::Voicing(
  pitches : ArrayView[@pitch.MidiNote],
) -> Voicing raise InvalidVoicing {
  guard pitches is [_, ..] else { raise InvalidVoicing }
  for i in 1..<pitches.length() {
    guard pitches[i - 1] < pitches[i] else { raise InvalidVoicing }
  }
  { pitches: pitches.to_owned(), }
}

///|
pub fn Voicing::pitches(self : Voicing) -> ArrayView[@pitch.MidiNote] {
  self.pitches[:]
}

///|
/// Lowest sounding pitch in this voicing.
pub fn Voicing::lowest(self : Voicing) -> @pitch.MidiNote {
  self.pitches[0]
}

///|
/// Highest sounding pitch in this voicing.
pub fn Voicing::highest(self : Voicing) -> @pitch.MidiNote {
  self.pitches[self.pitches.length() - 1]
}

///|
/// Index into an ascending voicing with Euclidean octave wrapping.
/// `0..len-1` selects directly, indices `>= len` wrap upward by octaves,
/// and negative indices wrap downward by octaves (`at_wrapped(k + len) == at_wrapped(k) + 12`).
/// Returns `None` if the wrapped MIDI pitch falls outside `0..127`.
pub fn Voicing::at_wrapped(self : Voicing, index : Int32) -> @pitch.MidiNote? {
  let len = self.pitches.length()
  let mut rem = index % len
  let mut octaves = index / len
  if rem < 0 {
    rem += len
    octaves -= 1
  }
  let target = self.pitches[rem].number.to_int64() + octaves.to_int64() * 12L
  guard target is (0L..<=127L) else { return None }
  Some(@pitch.MidiNote::assume_valid(target.to_int()))
}

///|
/// Return a copy of `self` with any slash bass removed, for upper-structure
/// rootless voicing where a dedicated bass role carries the bass pitch class.
fn Chord::without_bass(self : Chord) -> Chord {
  { ..self, pitch_set: self.upper_pitch_set, bass: None, }
}

///|
/// The set of pitch classes sounding in this voicing.
pub fn Voicing::pitch_set(self : Voicing) -> PitchSet {
  let mut set : PitchSet = Default::default()
  for note in self.pitches {
    set = set.insert(PitchClass::of_note(note))
  }
  set
}

///|
/// Voice the chord upward from `root`. When the chord carries a slash bass
/// different from its root, the bass is placed at the highest MIDI pitch of
/// that pitch class strictly below `root`.
pub fn Chord::voice(
  self : Chord,
  root : @pitch.MidiNote,
) -> Voicing raise InvalidVoicing {
  guard PitchClass::of_note(root) == self.root else { raise InvalidVoicing }
  let pitches : Array[@pitch.MidiNote] = []
  if self.bass is Some(bass_pc) && bass_pc != self.root {
    let bass_note = root.transpose(-bass_pc.distance_up(self.root)) catch {
      _ => raise InvalidVoicing
    }
    pitches.push(bass_note)
  }
  for interval in self.intervals() {
    let note = root.transpose(interval) catch { _ => raise InvalidVoicing }
    pitches.push(note)
  }
  Voicing(pitches)
}

///|
pub fn Chord::root_position(
  self : Chord,
  octave~ : Int32,
) -> Voicing raise InvalidVoicing {
  let root = self.root.in_octave(octave) catch { _ => raise InvalidVoicing }
  self.voice(root)
}
