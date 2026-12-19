///|
fn parse_chord_pitches(name : String) -> Array[Int32]? {
  let atom = @pattern.parse_chord_atom(name) catch { _ => return None }
  let voicing = atom.voicing() catch { _ => return None }
  Some(voicing.pitches().map(pitch => pitch.number()))
}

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
    @debug.assert_eq(parse_chord_pitches(case.0), Some(case.1))
  }
  @debug.assert_eq(@pattern.chord_notes("Dm", octave=2), Some([38.0, 41, 45]))
}

///|
test "malformed chord names are rejected" {
  for
    name in [
      "", "X", "Cfoo", "Cm15", "C713", "C#b", "Cb#", "C#b4", "C###", "C-1", "Ef",
      "Css", "Cs4",
    ] {
    @debug.assert_eq(parse_chord_pitches(name), None)
  }
}

///|
test "chord accidentals leave suspended quality intact" {
  @debug.assert_eq(parse_chord_pitches("C#sus4"), Some([61, 66, 68]))
  @debug.assert_eq(parse_chord_pitches("Dbsus2"), Some([61, 63, 68]))
  @debug.assert_eq(parse_chord_pitches("C#bsus4"), None)
}

///|
test "chord zero-prefixed register distinguishes major from numeric quality" {
  @debug.assert_eq(parse_chord_pitches("C06"), Some([84, 88, 91]))
  @debug.assert_eq(parse_chord_pitches("C07"), Some([96, 100, 103]))
  @debug.assert_eq(parse_chord_pitches("C09"), Some([120, 124, 127]))
  @debug.assert_eq(parse_chord_pitches("Db07"), Some([97, 101, 104]))
  @debug.assert_eq(parse_chord_pitches("C7"), Some([60, 64, 67, 70]))
  @debug.assert_eq(parse_chord_pitches("C007"), None)
  @debug.assert_eq(parse_chord_pitches("C10"), None)
}

///|
test "explicit chord atoms are strictly ascending MIDI pitches 0 to 127" {
  @debug.assert_eq(parse_chord_pitches("{0,60,127}"), Some([0, 60, 127]))
  @debug.assert_eq(parse_chord_pitches("{012,13}"), Some([12, 13]))
  for
    source in [
      "{}", "{,60}", "{60,}", "{60,,63}", "{60, 63}", "{60,63 }", "{60", "{60}x",
      "{128}", "{-1}", "{60,60}", "{63,60}", "{999999999999999999999}",
    ] {
    @debug.assert_eq(parse_chord_pitches(source), None)
  }
}

///|
test "chord names whose pitches leave MIDI 0 to 127 are rejected" {
  @debug.assert_eq(parse_chord_pitches("G09"), None)
  @debug.assert_eq(parse_chord_pitches("Cm7b59"), None)
  @debug.assert_eq(parse_chord_pitches("Cb0"), Some([11, 15, 18]))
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
    name in [
      "", "X", "Cfoo", "C#b", "Cb#", "C#b4", "C###", "C-", "C-0", "C007", "Css",
      "Dff", "Ef4",
    ] {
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
    ("dim7", Diminished7),
    ("7sus4", Dominant7Sus4),
    ("9", Dominant9),
    ("maj9", Major9),
    ("M9", Major9),
    ("m9", Minor9),
    ("min9", Minor9),
  ]
  for (name, quality) in names {
    @debug.assert_eq(
      parse_chord_pitches("C" + name),
      Some(
        @harmony.Chord(@harmony.PitchClass(0), quality)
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

///|
test "extended chords, alterations, additions, omissions and slash chords" {
  let cases : Array[(String, Array[Int32])] = [
    // Extended chords
    ("Cm9", [60, 63, 67, 70, 74]),
    ("Cm11", [60, 63, 67, 70, 74, 77]),
    ("F13", [65, 69, 72, 75, 79, 86]),
    ("Cmaj13", [60, 64, 67, 71, 74, 81]),
    ("Cm13", [60, 63, 67, 70, 74, 81]),
    ("CmMaj9", [60, 63, 67, 71, 74]),
    ("CmM9", [60, 63, 67, 71, 74]),
    ("Bmaj9", [71, 75, 78, 82, 85]),
    ("Em9", [64, 67, 71, 74, 78]),
    ("Emaj9", [64, 68, 71, 75, 78]),
    ("Fm9", [65, 68, 72, 75, 79]),
    ("Abmaj9", [68, 72, 75, 79, 82]),
    // Alterations
    ("G7b9", [67, 71, 74, 77, 80]),
    ("G7b9#5", [67, 71, 75, 77, 80]),
    ("G7#5b9", [67, 71, 75, 77, 80]),
    ("G7#9b13", [67, 71, 74, 77, 82, 87]),
    ("G7b13", [67, 71, 74, 77, 87]),
    ("G7b9#9", [67, 71, 74, 77, 80, 82]),
    // Lydian
    ("Abmaj7#11", [68, 72, 75, 79, 86]),
    // Additions and omissions
    ("C6add9", [60, 64, 67, 69, 74]),
    ("Cm6add9", [60, 63, 67, 69, 74]),
    ("Cadd9add11", [60, 64, 67, 74, 77]),
    ("Cmaj7no5", [60, 64, 71]),
    ("Cno5", [60, 64]),
    ("C7no3", [60, 67, 70]),
    // Slash chords (chord-tone bass and non-chord-tone bass)
    ("Fmaj7/C", [60, 65, 69, 72, 76]),
    ("Dbmaj7/C", [60, 61, 65, 68, 72]),
    ("Abmaj7/C", [60, 68, 72, 75, 79]),
    ("Cm9/G", [55, 60, 63, 67, 70, 74]),
    ("G/C", [60, 67, 71, 74]),
    ("Cm9/F", [53, 60, 63, 67, 70, 74]),
    ("Cm93/G", [43, 48, 51, 55, 58, 62]),
    ("Cm9/C", [60, 63, 67, 70, 74]),
  ]
  for case in cases {
    @debug.assert_eq(parse_chord_pitches(case.0), Some(case.1))
  }
}

///|
test "octave spellings and root accidentals remain deterministic and unambiguous" {
  let cases : Array[(String, Array[Int32])] = [
    ("C7", [60, 64, 67, 70]),
    ("C07", [96, 100, 103]),
    ("Cmaj7", [60, 64, 67, 71]),
    ("Cmaj73", [48, 52, 55, 59]),
    ("Cm93", [48, 51, 55, 58, 62]),
    ("C13", [60, 64, 67, 70, 74, 81]),
    ("C133", [48, 52, 55, 58, 62, 69]),
    ("Cmaj13", [60, 64, 67, 71, 74, 81]),
    ("Cmaj133", [48, 52, 55, 58 + 1, 62, 69]),
    ("CmMaj93", [48, 51, 55, 59, 62]),
    ("G7b93", [55, 59, 62, 65, 68]),
    // Root accidentals never collide with alterations on bare major
    ("F#5", [78, 82, 85]),
    ("Bb5", [82, 86, 89]),
    ("Cb5", [71, 75, 78]),
    ("Eb9", [63, 67, 70, 73, 77]),
    ("C#11", [61, 65, 68, 71, 75, 78]),
    ("Bb13", [70, 74, 77, 80, 84, 91]),
  ]
  for case in cases {
    @debug.assert_eq(parse_chord_pitches(case.0), Some(case.1))
  }
}

///|
test "named-pitch explicit voicings match numeric MIDI sets and enforce invariants" {
  @debug.assert_eq(
    parse_chord_pitches("{C3,Eb3,G3,Bb3,D4}"),
    parse_chord_pitches("{48,51,55,58,62}"),
  )
  @debug.assert_eq(
    parse_chord_pitches("{C3,Eb3,G3,Bb3,D4}"),
    Some([48, 51, 55, 58, 62]),
  )
  @debug.assert_eq(
    parse_chord_pitches("{B2,Eb3,F#3,Bb3,C#4}"),
    parse_chord_pitches("{47,51,54,58,61}"),
  )
  @debug.assert_eq(parse_chord_pitches("{C-1,C4,G9}"), Some([0, 60, 127]))
  // Reject missing octaves, mixed sets, spaces, duplicates, descending, out-of-range
  for
    bad in [
      "{C,E,G}", "{C3,E,G3}", "{48,Eb3}", "{C3,51}", "{C3, Eb3}", "{C3,C3}", "{C#3,Db3}",
      "{G3,C3}", "{C-2,C4}", "{C4,G#9}", "{H3}", "{C3,}", "{,C3}", "{}",
    ] {
    @debug.assert_eq(parse_chord_pitches(bad), None)
  }
}

///|
test "contradictory modifiers, unsupported syntax, and invalid slashes are rejected" {
  for
    bad in [
      // Disallowed parenthesized or colon modifier syntax
      "Abmaj7(#11)", "G7(b9,#5)", "Abmaj7:#11", "G7:b9:#5",
      // Contradictory or duplicate modifiers
       "G7b9b9", "G7b5#5", "G7#5no5", "G7no5#5", "Cmaj7no5no5", "C9b9", "C9add9",
      "Cm11#11", "F13b13", "Csus4no3", "Cdim#5", "Caugno5", "Cm7#9", "C7#5b13", "Cm7b5#11",
      // Invalid slash bass
       "Cm9/", "Cm9/X", "Cm9/2", "Cm9/G2", "Cm9/G/A", "Cm9/G#b", "/G",
    ] {
    @debug.assert_eq(parse_chord_pitches(bad), None)
  }
}

///|
test "parse_chord_atom distinguishes named harmonic identity from explicit voicings" {
  guard @pattern.parse_chord_atom("Dbmaj7/C") is Named(chord~, ..) else {
    fail("expected Named chord atom for Dbmaj7/C")
  }
  @debug.assert_eq(chord.root, @harmony.PitchClass(1))
  @debug.assert_eq(chord.bass, Some(@harmony.PitchClass(0)))

  guard @pattern.parse_chord_atom("{C3,Eb3,G3,Bb3,D4}")
    is Explicit(named_voicing) else {
    fail("expected Explicit voicing for named brace set")
  }
  guard @pattern.parse_chord_atom("{48,51,55,58,62}")
    is Explicit(numeric_voicing) else {
    fail("expected Explicit voicing for numeric brace set")
  }
  @debug.assert_eq(named_voicing, numeric_voicing)
}

///|
test "prop: named-pitch and numeric explicit voicings produce identical pitches" {
  let sharp_names = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
  ]
  let flat_names = [
    "C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B",
  ]
  @qc.quick_check_fn(
    (input : (Bool, Array[Int32])) => {
      let (use_flats, raw) = input
      let unique : Array[Int32] = []
      for x in raw {
        let p = (x % 128).abs()
        if !unique.contains(p) {
          unique.push(p)
        }
      }
      if unique.is_empty() {
        return true
      }
      unique.sort()
      let names = if use_flats { flat_names } else { sharp_names }
      let numeric_str = "{" + unique.map(p => p.to_string()).join(",") + "}"
      let named_str = "{" +
        unique
        .map(p => {
          let octave = p / 12 - 1
          names[p % 12] + octave.to_string()
        })
        .join(",") +
        "}"
      parse_chord_pitches(named_str) == Some(unique) &&
      parse_chord_pitches(named_str) == parse_chord_pitches(numeric_str)
    },
    max_success=500,
  )
}

///|
test "parse_chord_atom normalizes equivalent compound chord spellings" {
  @debug.assert_eq(
    @pattern.parse_chord_atom("Cm7b5"),
    @pattern.parse_chord_atom("Cø7"),
  )
  @debug.assert_eq(
    @pattern.parse_chord_atom("Cmin7b5"),
    @pattern.parse_chord_atom("Cø"),
  )
  @debug.assert_eq(
    @pattern.parse_chord_atom("G7b9#5"),
    @pattern.parse_chord_atom("Gaug7b9"),
  )
  @debug.assert_eq(
    @pattern.parse_chord_atom("G7#5b9"),
    @pattern.parse_chord_atom("G+7b9"),
  )
  guard @pattern.parse_chord_atom("Cadd9") is Named(chord~, ..) else {
    fail("expected Named chord")
  }
  @debug.assert_eq(
    chord,
    @harmony.Chord(@harmony.PitchClass(0), Major, modifiers=[Add(Add9)]),
  )
  @debug.assert_eq(chord.quality, @harmony.ChordQuality::Major)
  @debug.assert_eq(chord.modifiers(), [Add(Add9)])
}

///|
test "parse_chord_atom surfaces typed ChordParseError diagnostics" {
  let try_parse = fn(
    name : String,
  ) -> Result[@pattern.ChordAtom, @pattern.ChordParseError] {
    try @pattern.parse_chord_atom(name) catch {
      err => Err(err)
    } noraise {
      atom => Ok(atom)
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
  assert_true(try_parse("{64,60}") is Err(InvalidVoicing))
  assert_true(try_parse("{C,E,G}") is Err(InvalidSyntax(_)))
  assert_true(try_parse("C6/9") is Err(InvalidSyntax(_)))
}
