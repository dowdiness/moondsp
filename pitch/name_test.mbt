///|
test "a MIDI number has a name when it is a note" {
  for
    case in [
      (60.0, Some("C4")),
      (69.0, Some("A4")),
      (61.0, Some("C#4")),
      (0.0, Some("C-1")),
      (-1.0, Some("B-2")),
      (60.5, None),
      (241.0, None),
      (0.0 / 0.0, None),
    ] {
    assert_eq(@pitch.note_name(case.0), case.1)
  }
  assert_eq(@pitch.RootPitch(60.5).name(), "MIDI 60.5")
}
