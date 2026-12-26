///|
test "MidiNote::parse accepts unsigned MIDI integers 0..127 and leading zeros" {
  let cases : Array[(String, Int32)] = [
    ("0", 0),
    ("00", 0),
    ("012", 12),
    ("60", 60),
    ("127", 127),
  ]
  for case in cases {
    @debug.assert_eq(
      @pitch.MidiNote::parse(case.0).map(n => n.number()),
      Some(case.1),
    )
    @debug.assert_eq(
      @pitch.MidiNote::parse(case.0, default_octave=4).map(n => n.number()),
      Some(case.1),
    )
  }
  for bad in ["+60", "-1", "128", "999999999999999999999", "60 ", " 60"] {
    @debug.assert_eq(@pitch.MidiNote::parse(bad), None)
  }
}

///|
test "MidiNote::parse accepts Scientific Pitch Notation with C4 = 60" {
  let explicit_cases : Array[(String, Int32)] = [
    ("C4", 60),
    ("A4", 69),
    ("F#3", 54),
    ("Bb5", 82),
    ("Eb6", 87),
    ("Cb4", 59),
    ("B#4", 72),
    ("Cb0", 11),
    ("B#8", 120),
    ("C-1", 0),
    ("C#-1", 1),
    ("B-1", 11),
    ("B#-1", 12),
    ("G9", 127),
  ]
  for case in explicit_cases {
    @debug.assert_eq(
      @pitch.MidiNote::parse(case.0).map(n => n.number()),
      Some(case.1),
    )
    @debug.assert_eq(
      @pitch.MidiNote::parse(case.0, default_octave=4).map(n => n.number()),
      Some(case.1),
    )
  }
  let bare_cases : Array[(String, Int32)] = [
    ("C", 60),
    ("C#", 61),
    ("C##", 62),
    ("Dbb", 60),
    ("Eb", 63),
  ]
  for case in bare_cases {
    @debug.assert_eq(@pitch.MidiNote::parse(case.0), None)
    @debug.assert_eq(
      @pitch.MidiNote::parse(case.0, default_octave=4).map(n => n.number()),
      Some(case.1),
    )
  }
}

///|
test "MidiNote::parse rejects malformed names, out-of-range pitches, and overflowing octaves" {
  for
    bad in [
      "", "X", "Cfoo", "C#b", "Cb#", "C#b4", "C###", "C-", "C-0", "C07", "C007",
      "Css", "Dff", "Ef4", "C10", "C-2", "C99", "B#9", "G#9", "Ab9", "A9", "Cb-1",
      "C4294967299", "C-4294967299", "C999999999999", "C101", "C-101",
    ] {
    @debug.assert_eq(@pitch.MidiNote::parse(bad), None)
    @debug.assert_eq(@pitch.MidiNote::parse(bad, default_octave=4), None)
  }
  @debug.assert_eq(
    @pitch.MidiNote::parse("G", default_octave=9),
    Some(@pitch.MidiNote(127)),
  )
  @debug.assert_eq(@pitch.MidiNote::parse("G#", default_octave=9), None)
  @debug.assert_eq(@pitch.MidiNote::parse("G", default_octave=-2), None)
  @debug.assert_eq(@pitch.MidiNote::parse("C", default_octave=1000000000), None)
}
