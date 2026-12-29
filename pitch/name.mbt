///|
let note_names : ReadOnlyArray[String] = [
  "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
]

///|
/// The note at a MIDI number, as a score writes it: 60 is `C4`. `None` between two
/// notes, and more than ten octaves outside MIDI.
pub fn note_name(midi : Double) -> String? {
  guard midi == midi.floor() && midi >= -120.0 && midi <= 240.0 else {
    return None
  }
  let midi = midi.to_int()
  let class = (midi % 12 + 12) % 12
  Some("\{note_names[class]}\{(midi - class) / 12 - 1}")
}

///|
/// Its note, or its MIDI number when it is between two.
pub fn RootPitch::name(self : RootPitch) -> String {
  note_name(self.midi).unwrap_or("MIDI \{self.midi}")
}
