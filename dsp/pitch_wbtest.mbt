///|
test "hz_of_note is midi_to_hz for every note" {
  for number in 0..<=127 {
    let note = @pitch.MidiNote::assume_valid(number)
    assert_eq(hz_of_note(note), midi_to_hz(number.to_double()))
  }
}
