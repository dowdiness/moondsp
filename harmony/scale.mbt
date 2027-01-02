///|
/// A scale without its root: which tones an octave has above whatever note it
/// is built on.
#derive(Eq, Debug)
pub(all) enum Scale {
  Major
  NaturalMinor
  MajorPentatonic
  MinorPentatonic
  Dorian
  Mixolydian
  Lydian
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
let natural_minor_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(3),
  @pitch.Interval(5),
  @pitch.Interval(7),
  @pitch.Interval(8),
  @pitch.Interval(10),
]

///|
let major_pentatonic_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(4),
  @pitch.Interval(7),
  @pitch.Interval(9),
]

///|
let minor_pentatonic_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(3),
  @pitch.Interval(5),
  @pitch.Interval(7),
  @pitch.Interval(10),
]

///|
let dorian_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(3),
  @pitch.Interval(5),
  @pitch.Interval(7),
  @pitch.Interval(9),
  @pitch.Interval(10),
]

///|
let mixolydian_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(4),
  @pitch.Interval(5),
  @pitch.Interval(7),
  @pitch.Interval(9),
  @pitch.Interval(10),
]

///|
let lydian_scale : ReadOnlyArray[@pitch.Interval] = [
  @pitch.Interval(0),
  @pitch.Interval(2),
  @pitch.Interval(4),
  @pitch.Interval(6),
  @pitch.Interval(7),
  @pitch.Interval(9),
  @pitch.Interval(11),
]

///|
/// The scale's tones within one octave, upward from the root, which is the
/// first. Allocates nothing.
pub fn Scale::intervals(self : Scale) -> ReadOnlyArray[@pitch.Interval] {
  match self {
    Major => major_scale
    NaturalMinor => natural_minor_scale
    MajorPentatonic => major_pentatonic_scale
    MinorPentatonic => minor_pentatonic_scale
    Dorian => dorian_scale
    Mixolydian => mixolydian_scale
    Lydian => lydian_scale
  }
}

///|
fn Scale::contains(
  self : Scale,
  root : PitchClass,
  note : @pitch.MidiNote,
) -> Bool {
  let above_root = root.distance_up(PitchClass::of_note(note))
  for interval in self.intervals() {
    if interval == above_root {
      return true
    }
  }
  false
}

///|
/// The note on a degree of the scale built on `root`. As in a `Key`, degree 1
/// is the root. Degrees go on past the octave both ways: in a scale of seven
/// tones, 8 is the root an octave up and 0 the tone below the root.
///
/// A degree outside MIDI gives the scale's highest or lowest tone inside it,
/// so a pad always has a note and it is always in the scale. Allocates nothing.
pub fn Scale::degree_to_midi(
  self : Scale,
  root : @pitch.MidiNote,
  degree : Int32,
) -> @pitch.MidiNote {
  let intervals = self.intervals()
  let count = intervals.length()
  let mut step = degree % count - 1
  let mut octave = degree / count
  if step < 0 {
    step += count
    octave -= 1
  }
  // Twelve octaves from any root, every tone is outside MIDI, so an octave
  // further away changes nothing and the sum cannot overflow.
  let number = root.number +
    octave.clamp(min=-12, max=12) * 12 +
    intervals[step].semitones
  self.quantize(PitchClass::of_note(root), @pitch.MidiNote::clamped(number))
}

///|
/// The tone nearest to `note` in the scale built on `root`, and the lower one
/// when two are equally near. Allocates nothing.
pub fn Scale::quantize(
  self : Scale,
  root : PitchClass,
  note : @pitch.MidiNote,
) -> @pitch.MidiNote {
  // MIDI has more than ten octaves, so a tone is found within one of them.
  for distance = 0; ; distance = distance + 1 {
    let below = @pitch.MidiNote::clamped(note.number - distance)
    if self.contains(root, below) {
      break below
    }
    let above = @pitch.MidiNote::clamped(note.number + distance)
    if self.contains(root, above) {
      break above
    }
  }
}
