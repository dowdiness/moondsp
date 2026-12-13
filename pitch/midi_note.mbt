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
