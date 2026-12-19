///|
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct MidiNote {
  priv number : Int32
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidMidiNote {
  InvalidMidiNote(Int32)
}

///|
pub fn MidiNote::MidiNote(number : Int32) -> MidiNote raise InvalidMidiNote {
  guard number >= 0 && number <= 127 else { raise InvalidMidiNote(number) }
  { number, }
}

///|
pub fn MidiNote::assume_valid(number : Int32) -> MidiNote {
  guard number >= 0 && number <= 127 else { abort("not a MIDI note") }
  { number, }
}

///|
pub fn MidiNote::number(self : MidiNote) -> Int32 {
  self.number
}

///|
/// Transpose this note by `interval`, failing if the result leaves MIDI 0..127.
pub fn MidiNote::transpose(
  self : MidiNote,
  interval : Interval,
) -> MidiNote raise InvalidMidiNote {
  MidiNote(self.number + interval.semitones())
}

///|
/// Signed chromatic interval from `self` to `other`.
pub fn MidiNote::interval_to(self : MidiNote, other : MidiNote) -> Interval {
  Interval(other.number - self.number)
}
