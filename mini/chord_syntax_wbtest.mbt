///|
fn parse_chord_pitches(name : String) -> Array[Int32]? {
  let step = parse_chord_step(name) catch { _ => return None }
  let voicing = default_voicing(step) catch { _ => return None }
  Some(voicing.pitches().map(pitch => pitch.number()))
}

///|
test "mini chord syntax parses standard chord symbols" {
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
    ("C7", [60, 64, 67, 70]),
    ("Cmaj7", [60, 64, 67, 71]),
    ("Cm9", [60, 63, 67, 70, 74]),
    ("C13", [60, 64, 67, 70, 74, 81]),
    ("Cmaj13", [60, 64, 67, 71, 74, 81]),
    ("Fmaj7/C", [60, 65, 69, 72, 76]),
    ("Cm9/G", [55, 60, 63, 67, 70, 74]),
    ("Eb9", [63, 67, 70, 73, 77]),
    ("C#11", [61, 65, 68, 71, 75, 78]),
    ("Bb13", [70, 74, 77, 80, 84, 91]),
  ]
  for case in cases {
    @debug.assert_eq(parse_chord_pitches(case.0), Some(case.1))
  }
}

///|
test "mini chord syntax rejects malformed names and trailing octave suffixes" {
  for
    name in [
      "", "X", "Cfoo", "Cm15", "C713", "C#b", "Cb#", "C#b4", "C###", "C-1", "Ef",
      "Css", "Cs4", "C#bsus4", "Dm3", "C2", "C07", "Cm93/G", "F#5", "Cb4", "C007",
      "C10",
    ] {
    @debug.assert_eq(parse_chord_pitches(name), None)
  }
}

///|
test "mini explicit voicings accept MIDI numbers, note names, and mixed entries in 0..127" {
  @debug.assert_eq(parse_chord_pitches("{0,60,127}"), Some([0, 60, 127]))
  @debug.assert_eq(parse_chord_pitches("{012,13}"), Some([12, 13]))
  @debug.assert_eq(
    parse_chord_pitches("{C3,Eb3,G3,Bb3,D4}"),
    parse_chord_pitches("{48,51,55,58,62}"),
  )
  @debug.assert_eq(
    parse_chord_pitches("{C3,Eb3,G3,Bb3,D4}"),
    Some([48, 51, 55, 58, 62]),
  )
  @debug.assert_eq(
    parse_chord_pitches("{48,Eb3,55,Bb3,62}"),
    Some([48, 51, 55, 58, 62]),
  )
  @debug.assert_eq(
    parse_chord_pitches("{B2,Eb3,F#3,Bb3,C#4}"),
    parse_chord_pitches("{47,51,54,58,61}"),
  )
  @debug.assert_eq(parse_chord_pitches("{C-1,C4,G9}"), Some([0, 60, 127]))
  for
    bad in [
      "{}", "{,60}", "{60,}", "{60,,63}", "{60, 63}", "{60,63 }", "{60", "{60}x",
      "{128}", "{-1}", "{60,60}", "{63,60}", "{999999999999999999999}", "{C,E,G}",
      "{C3,E,G3}", "{C3, Eb3}", "{C3,C3}", "{C#3,Db3}", "{G3,C3}", "{C-2,C4}", "{C4,G#9}",
      "{H3}", "{C3,}", "{,C3}",
    ] {
    @debug.assert_eq(parse_chord_pitches(bad), None)
  }
}

///|
test "mini parse_chord_step distinguishes named harmonic identity from explicit voicings" {
  guard parse_chord_step("Dbmaj7/C") is Named(chord) else {
    fail("expected Named chord step for Dbmaj7/C")
  }
  @debug.assert_eq(chord.root, @harmony.PitchClass(1))
  @debug.assert_eq(chord.bass, Some(@harmony.PitchClass(0)))
  guard parse_chord_step("{C3,Eb3,G3,Bb3,D4}") is Explicit(named_voicing) else {
    fail("expected Explicit voicing for named brace set")
  }
  guard parse_chord_step("{48,51,55,58,62}") is Explicit(numeric_voicing) else {
    fail("expected Explicit voicing for numeric brace set")
  }
  @debug.assert_eq(named_voicing, numeric_voicing)
}

///|
test "mini parse_chord_step surfaces typed error diagnostics directly" {
  let try_parse = fn(
    name : String,
  ) -> Result[@harmony.HarmonicStep, MiniChordParseError] {
    try parse_chord_step(name) catch {
      err => Err(err)
    } noraise {
      step => Ok(step)
    }
  }
  assert_true(
    try_parse("G7b9b9") is Err(Standard(InvalidHarmony(DuplicateModifier(_)))),
  )
  assert_true(
    try_parse("G7b5#5") is Err(Standard(InvalidHarmony(ConflictingModifier(_)))),
  )
  assert_true(
    try_parse("Csus4no3")
    is Err(Standard(InvalidHarmony(MissingOmittedTone(No3)))),
  )
  guard try_parse("Cm7#9")
    is Err(Standard(InvalidHarmony(DuplicatePitchClass(pc)))) else {
    fail("expected DuplicatePitchClass for Cm7#9")
  }
  @debug.assert_eq(pc, @harmony.PitchClass(3))
  assert_true(try_parse("{64,60}") is Err(InvalidVoicing))
  assert_true(try_parse("{C,E,G}") is Err(InvalidSyntax(_)))
  assert_true(try_parse("C6/9") is Err(Standard(InvalidSyntax(_))))
  guard try_parse("Cx3") is Err(Standard(InvalidSyntax(msg))) else {
    fail("expected InvalidSyntax for Cx3")
  }
  @debug.assert_eq(msg, "unrecognized chord suffix 'x3'")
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
