///|
test "the root letter, accidentals and octave set the root pitch" {
  let cases : Array[(String, Array[Int32])] = [
    ("C", [60, 64, 67]),
    ("d", [62, 66, 69]),
    ("Em", [64, 67, 71]),
    ("F#m7", [66, 69, 73, 76]),
    ("Gbmaj7", [66, 70, 73, 77]),
    ("A+7", [69, 73, 77, 79]),
    ("Bb", [70, 74, 77]),
    ("Ef", [63, 67, 70]),
    ("C##", [62, 66, 69]),
    ("Dbb", [60, 64, 67]),
    ("C2", [36, 40, 43]),
    ("Bb3", [58, 62, 65]),
    ("F#5", [78, 82, 85]),
    ("Dm3", [50, 53, 57]),
    // The octave belongs to the letter, so Cb4 sits below C4 and B#4 above B4.
    ("Cb4", [59, 63, 66]),
    ("B#4", [72, 76, 79]),
  ]
  for case in cases {
    @debug.assert_eq(@pattern.parse_chord(case.0), Some(case.1))
  }
  @debug.assert_eq(@pattern.chord_notes("Dm", octave=2), Some([38.0, 41, 45]))
}

///|
test "malformed chord names are rejected" {
  for name in ["", "X", "Cfoo", "Cm13", "C#b", "Cb#", "C#b4", "C###", "C-1"] {
    @debug.assert_eq(@pattern.parse_chord(name), None)
  }
}

///|
test "chord accidentals leave suspended quality intact" {
  @debug.assert_eq(@pattern.parse_chord("C#sus4"), Some([61, 66, 68]))
  @debug.assert_eq(@pattern.parse_chord("Dbsus2"), Some([61, 63, 68]))
  @debug.assert_eq(@pattern.parse_chord("Csssus4"), Some([62, 67, 69]))
  @debug.assert_eq(@pattern.parse_chord("Dfsus43"), Some([49, 54, 56]))
  @debug.assert_eq(@pattern.parse_chord("C#bsus4"), None)
}

///|
test "chord zero-prefixed register distinguishes major from numeric quality" {
  @debug.assert_eq(@pattern.parse_chord("C06"), Some([84, 88, 91]))
  @debug.assert_eq(@pattern.parse_chord("C07"), Some([96, 100, 103]))
  @debug.assert_eq(@pattern.parse_chord("C09"), Some([120, 124, 127]))
  @debug.assert_eq(@pattern.parse_chord("Db07"), Some([97, 101, 104]))
  @debug.assert_eq(@pattern.parse_chord("C7"), Some([60, 64, 67, 70]))
  @debug.assert_eq(@pattern.parse_chord("C007"), None)
  @debug.assert_eq(@pattern.parse_chord("C10"), None)
}

///|
test "explicit chord atoms are strictly ascending MIDI pitches 0 to 127" {
  @debug.assert_eq(@pattern.parse_chord("{0,60,127}"), Some([0, 60, 127]))
  @debug.assert_eq(@pattern.parse_chord("{012,13}"), Some([12, 13]))
  for
    source in [
      "{}", "{,60}", "{60,}", "{60,,63}", "{60, 63}", "{60,63 }", "{60", "{60}x",
      "{128}", "{-1}", "{60,60}", "{63,60}", "{999999999999999999999}",
    ] {
    @debug.assert_eq(@pattern.parse_chord(source), None)
  }
}

///|
test "chord names whose pitches leave MIDI 0 to 127 are rejected" {
  @debug.assert_eq(@pattern.parse_chord("G09"), None)
  @debug.assert_eq(@pattern.parse_chord("Cm7b59"), None)
  @debug.assert_eq(@pattern.parse_chord("Cb0"), Some([11, 15, 18]))
  @debug.assert_eq(@pattern.chord_notes("G", octave=9), None)
  @debug.assert_eq(@pattern.chord_notes("G", octave=-2), None)
}

///|
test "note names give MIDI pitches with octave 4 by default" {
  let cases : Array[(String, Double)] = [
    ("C4", 60),
    ("A4", 69),
    ("F#3", 54),
    ("Bb5", 82),
    ("Eb6", 87),
    ("C", 60),
    ("C#", 61),
    ("C##", 62),
    ("Dbb", 60),
    ("Css", 62),
    ("Dff", 60),
    ("Cb4", 59),
    ("B#4", 72),
    ("C-1", 0),
    ("C#-1", 1),
    ("B-1", 11),
    ("B#-1", 12),
    ("C07", 96),
    ("G9", 127),
  ]
  for case in cases {
    @debug.assert_eq(@pattern.note_name_to_midi(case.0), Some(case.1))
  }
  for
    name in ["", "X", "Cfoo", "C#b", "Cb#", "C#b4", "C###", "C-", "C-0", "C007"] {
    @debug.assert_eq(@pattern.note_name_to_midi(name), None)
  }
}

///|
test "every quality name parses to its quality" {
  let names : Array[(String, @harmony.ChordQuality)] = [
    ("", Major),
    ("m", Minor),
    ("min", Minor),
    ("dim", Diminished),
    ("aug", Augmented),
    ("+", Augmented),
    ("sus2", Sus2),
    ("sus4", Sus4),
    ("6", Major6),
    ("m6", Minor6),
    ("7", Dominant7),
    ("maj7", Major7),
    ("M7", Major7),
    ("m7", Minor7),
    ("min7", Minor7),
    ("mMaj7", MinorMajor7),
    ("mM7", MinorMajor7),
    ("m7b5", HalfDiminished7),
    ("ø7", HalfDiminished7),
    ("ø", HalfDiminished7),
    ("dim7", Diminished7),
    ("aug7", Augmented7),
    ("+7", Augmented7),
    ("7sus4", Dominant7Sus4),
    ("add9", Add9),
    ("9", Dominant9),
    ("maj9", Major9),
    ("M9", Major9),
    ("m9", Minor9),
    ("min9", Minor9),
  ]
  for entry in names {
    let (name, quality) = entry
    @debug.assert_eq(
      @pattern.parse_chord("C" + name),
      Some(
        quality
        .voice(@pitch.MidiNote(60))
        .pitches()
        .map(pitch => pitch.number()),
      ),
    )
  }
}

///|
test "note_name_to_midi rejects MIDI out-of-range and overflowing octaves" {
  for
    name in [
      "C10", "C-2", "C99", "B#9", "G#9", "Ab9", "A9", "Cb-1", "C4294967299", "C-4294967299",
      "C999999999999", "C101", "C-101",
    ] {
    @debug.assert_eq(@pattern.note_name_to_midi(name), None)
  }
}
