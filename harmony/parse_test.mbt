///|
fn parse_standard_pitches(
  symbol : String,
  octave~ : Int32 = 4,
) -> Array[Int32]? {
  let chord = @harmony.Chord::parse(symbol) catch { _ => return None }
  let voicing = chord.root_position(octave~) catch { _ => return None }
  Some(voicing.pitches().map(p => p.number()))
}

///|
test "PitchClass::parse accepts standard spellings and rejects malformed input" {
  let cases : Array[(String, Int32)] = [
    ("C", 0),
    ("c", 0),
    ("C#", 1),
    ("Db", 1),
    ("C##", 2),
    ("Dbb", 0),
    ("Cb", 11),
    ("B#", 0),
    ("Bb", 10),
  ]
  for case in cases {
    @debug.assert_eq(
      @harmony.PitchClass::parse(case.0),
      Some(@harmony.PitchClass(case.1)),
    )
  }
  for bad in ["", "X", "C4", "C#b", "Cb#", "C###", "Bbbb", "Cs", "Ef"] {
    @debug.assert_eq(@harmony.PitchClass::parse(bad), None)
  }
}

///|
test "Chord::parse handles every standard quality" {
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
    ("dim7", Diminished7),
    ("7sus4", Dominant7Sus4),
    ("9", Dominant9),
    ("maj9", Major9),
    ("M9", Major9),
    ("m9", Minor9),
    ("min9", Minor9),
    ("mMaj9", MinorMajor9),
    ("mM9", MinorMajor9),
    ("11", Dominant11),
    ("maj11", Major11),
    ("M11", Major11),
    ("m11", Minor11),
    ("min11", Minor11),
    ("13", Dominant13),
    ("maj13", Major13),
    ("M13", Major13),
    ("m13", Minor13),
    ("min13", Minor13),
  ]
  for pair in names {
    let chord = @harmony.Chord::parse("C" + pair.0)
    @debug.assert_eq(chord.quality, pair.1)
  }
}

///|
test "Chord::parse handles extended chords, alterations, additions, omissions and slash chords" {
  let cases : Array[(String, Array[Int32])] = [
    ("C", [60, 64, 67]),
    ("d", [62, 66, 69]),
    ("Em", [64, 67, 71]),
    ("F#m7", [66, 69, 73, 76]),
    ("Gbmaj7", [66, 70, 73, 77]),
    ("A+7", [69, 73, 77, 79]),
    ("C#sus4", [61, 66, 68]),
    ("Dbsus2", [61, 63, 68]),
    ("Cm9", [60, 63, 67, 70, 74]),
    ("Cm11", [60, 63, 67, 70, 74, 77]),
    ("F13", [65, 69, 72, 75, 79, 86]),
    ("Cmaj13", [60, 64, 67, 71, 74, 81]),
    ("Cm13", [60, 63, 67, 70, 74, 81]),
    ("CmMaj9", [60, 63, 67, 71, 74]),
    ("G7b9", [67, 71, 74, 77, 80]),
    ("G7b9#5", [67, 71, 75, 77, 80]),
    ("G7#5b9", [67, 71, 75, 77, 80]),
    ("G7#9b13", [67, 71, 74, 77, 82, 87]),
    ("G7b13", [67, 71, 74, 77, 87]),
    ("G7b9#9", [67, 71, 74, 77, 80, 82]),
    ("Abmaj7#11", [68, 72, 75, 79, 86]),
    ("C6add9", [60, 64, 67, 69, 74]),
    ("Cm6add9", [60, 63, 67, 69, 74]),
    ("Cadd9add11", [60, 64, 67, 74, 77]),
    ("Cmaj7no5", [60, 64, 71]),
    ("Cno5", [60, 64]),
    ("C7no3", [60, 67, 70]),
    ("Fmaj7/C", [60, 65, 69, 72, 76]),
    ("Dbmaj7/C", [60, 61, 65, 68, 72]),
    ("Abmaj7/C", [60, 68, 72, 75, 79]),
    ("Cm9/G", [55, 60, 63, 67, 70, 74]),
    ("G/C", [60, 67, 71, 74]),
    ("Cm9/F", [53, 60, 63, 67, 70, 74]),
    ("Cm9/C", [60, 63, 67, 70, 74]),
    ("Eb9", [63, 67, 70, 73, 77]),
    ("C#11", [61, 65, 68, 71, 75, 78]),
    ("Bb13", [70, 74, 77, 80, 84, 91]),
  ]
  for case in cases {
    @debug.assert_eq(parse_standard_pitches(case.0), Some(case.1))
  }
}

///|
test "Chord::parse normalizes equivalent compound spellings" {
  @debug.assert_eq(
    @harmony.Chord::parse("Cm7b5"),
    @harmony.Chord::parse("Cø7"),
  )
  @debug.assert_eq(
    @harmony.Chord::parse("Cmin7b5"),
    @harmony.Chord::parse("Cø"),
  )
  @debug.assert_eq(
    @harmony.Chord::parse("G7b9#5"),
    @harmony.Chord::parse("Gaug7b9"),
  )
  @debug.assert_eq(
    @harmony.Chord::parse("G7#5b9"),
    @harmony.Chord::parse("G+7b9"),
  )
  let chord = @harmony.Chord::parse("Cadd9")
  @debug.assert_eq(
    chord,
    @harmony.Chord(@harmony.PitchClass(0), Major, modifiers=[Add(Add9)]),
  )
}

///|
test "Chord::parse rejects Mini dialect, malformed syntax, and invalid harmony" {
  let try_parse = fn(
    name : String,
  ) -> Result[@harmony.Chord, @harmony.ChordParseError] {
    try @harmony.Chord::parse(name) catch {
      err => Err(err)
    } noraise {
      chord => Ok(chord)
    }
  }
  assert_true(try_parse("G7b9b9") is Err(InvalidHarmony(DuplicateModifier(_))))
  assert_true(
    try_parse("G7b5#5") is Err(InvalidHarmony(ConflictingModifier(_))),
  )
  assert_true(
    try_parse("Csus4no3") is Err(InvalidHarmony(MissingOmittedTone(No3))),
  )
  @debug.assert_eq(
    try_parse("Cm7#9"),
    Err(InvalidHarmony(DuplicatePitchClass(@harmony.PitchClass(3)))),
  )
  // Mini-only octaves and brace voicings do not belong in universal Chord::parse
  for
    bad in [
      "", "X", "Cfoo", "Dm3", "Cm93/G", "{C3,Eb3,G3}", "{48,51,55}", "C#b", "C#bsus4",
      "C6/9", "Cm9/", "Cm9/X", "Cm9/G/A", "/G", "Abmaj7(#11)",
    ] {
    assert_true(try_parse(bad) is Err(_))
  }
}
