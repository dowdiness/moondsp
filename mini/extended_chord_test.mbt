///|
fn chord_event_pitches(
  events : Array[@pattern.Event[@score.ScoreEvent]],
) -> Array[Int32] {
  let pitches : Array[Int32] = []
  for event in events {
    if pitch_of(event.value) is Some(midi) {
      pitches.push(midi.to_int())
    }
  }
  pitches
}

///|
fn unique_sorted_pitches(
  events : Array[@pattern.Event[@score.ScoreEvent]],
) -> Array[Int32] {
  let pitches = chord_event_pitches(events)
  pitches.sort()
  let unique : Array[Int32] = []
  for p in pitches {
    if unique.is_empty() || unique[unique.length() - 1] != p {
      unique.push(p)
    }
  }
  unique
}

///|
test "extended chords, alterations, additions, omissions and slash chords compile in Mini" {
  let cases : Array[(String, Array[Int32])] = [
    ("chord(\"Cm9\")", [60, 63, 67, 70, 74]),
    ("chord(\"Abmaj7#11\")", [68, 72, 75, 79, 86]),
    ("chord(\"G7b9#5\")", [67, 71, 75, 77, 80]),
    ("chord(\"CmMaj9\")", [60, 63, 67, 71, 74]),
    ("chord(\"Cm6add9\")", [60, 63, 67, 69, 74]),
    ("chord(\"Cmaj7no5\")", [60, 64, 71]),
    ("chord(\"Cm11\")", [60, 63, 67, 70, 74, 77]),
    ("chord(\"F13\")", [65, 69, 72, 75, 79, 86]),
    ("chord(\"Cmaj13\")", [60, 64, 67, 71, 74, 81]),
    ("chord(\"G7#9b13\")", [67, 71, 74, 77, 82, 87]),
    ("chord(\"Cadd9add11\")", [60, 64, 67, 74, 77]),
    ("chord(\"Fmaj7/C\")", [60, 65, 69, 72, 76]),
    ("chord(\"Dbmaj7/C\")", [60, 61, 65, 68, 72]),
    ("chord(\"Abmaj7/C\")", [60, 68, 72, 75, 79]),
    ("chord(\"G/C\")", [60, 67, 71, 74]),
  ]
  for case in cases {
    let pat = @mini.parse(case.0)
    let events = query_one_cycle(pat)
    @debug.assert_eq(chord_event_pitches(events), case.1)
  }
}

///|
test "named-pitch voicings produce identical pitches and spans to numeric MIDI sets" {
  let named = query_one_cycle(
    @mini.parse("chord(\"{C3,Eb3,G3,Bb3,D4} {B2,Eb3,F#3,Bb3,C#4}\")"),
  )
  let numeric = query_one_cycle(
    @mini.parse("chord(\"{48,51,55,58,62} {47,51,54,58,61}\")"),
  )
  @debug.assert_eq(named.length(), 10)
  @debug.assert_eq(named.length(), numeric.length())
  for i in 0..<named.length() {
    @debug.assert_eq(named[i].whole, numeric[i].whole)
    @debug.assert_eq(named[i].part, numeric[i].part)
    @debug.assert_eq(pitch_of(named[i].value), pitch_of(numeric[i].value))
  }
}

///|
test "three chord representations coexist in one pattern" {
  let pat = @mini.parse(
    "chord(\"Cm9 Abmaj7#11 {48,51,55,59,62} {F3,Ab3,C4,Eb4,G4}\")",
  )
  let events = query_one_cycle(pat)
  // 4 chords × 5 tones = 20 events
  @debug.assert_eq(events.length(), 20)
  @debug.assert_eq(chord_event_pitches(events), [
    60, 63, 67, 70, 74, 68, 72, 75, 79, 86, 48, 51, 55, 59, 62, 53, 56, 60, 63, 67,
  ])
}

///|
test "extended chords and slash chords compose with rhythmic modifiers" {
  // Euclid: 3 pulses × 5 voices = 15 events
  let euclid = query_one_cycle(@mini.parse("chord(\"G7b9#5(3,8)\")"))
  @debug.assert_eq(euclid.length(), 15)
  @debug.assert_eq(unique_sorted_pitches(euclid), [67, 71, 75, 77, 80])

  // Slash chord + time stretch: Cm9/G/2 spans 2 cycles with bass G3(55)
  let slash_slow = @mini.parse("chord(\"Cm9/G/2\")")
  let cycle0 = slash_slow.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  @debug.assert_eq(chord_event_pitches(cycle0), [55, 60, 63, 67, 70, 74])
  for event in cycle0 {
    @debug.assert_eq(
      event.whole,
      Some(
        @pattern.TimeSpan(
          @time.Rational::from_int(0),
          @time.Rational::from_int(2),
        ),
      ),
    )
  }

  // Plain chord + time stretch: Cm9/2 remains time stretch, not slash bass
  let plain_slow = @mini.parse("chord(\"Cm9/2\")")
  let plain_cycle0 = plain_slow.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  @debug.assert_eq(chord_event_pitches(plain_cycle0), [60, 63, 67, 70, 74])
  for event in plain_cycle0 {
    @debug.assert_eq(
      event.whole,
      Some(
        @pattern.TimeSpan(
          @time.Rational::from_int(0),
          @time.Rational::from_int(2),
        ),
      ),
    )
  }

  // Weight, group, repeat, degrade, comma overlay, rests
  let weighted = query_one_cycle(@mini.parse("chord(\"Abmaj7#11@2 ~ Ebmaj7\")"))
  @debug.assert_eq(weighted.length(), 9)
  @debug.assert_eq(
    weighted[0].whole,
    Some(@pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational(1L, 2L))),
  )

  let grouped = query_one_cycle(@mini.parse("chord(\"[Cm9 Bmaj9]\")"))
  @debug.assert_eq(grouped.length(), 10)

  let repeated_degraded = query_one_cycle(@mini.parse("chord(\"Cm9*2 G7b9?\")"))
  assert_true(repeated_degraded.length() >= 10)

  let overlay = query_one_cycle(@mini.parse("chord(\"Cm9, Abmaj7#11\")"))
  @debug.assert_eq(overlay.length(), 10)
}

///|
test "malformed extended chords, disallowed syntax and invalid slashes are rejected" {
  for
    source in [
      "chord(\"Abmaj7(#11)\")", "chord(\"G7(b9,#5)\")", "chord(\"Abmaj7:#11\")",
      "chord(\"G7:b9:#5\")", "chord(\"Cm9/\")", "chord(\"Cm9/X\")", "chord(\"Cm9/G/A\")",
      "chord(\"Cm9/G2\")", "chord(\"G7#5no5\")", "chord(\"G7b9b9\")", "chord(\"Cm7#9\")",
      "chord(\"{C,E,G}\")", "chord(\"{48,Eb3}\")", "chord(\"{C3,C3}\")", "chord(\"{C#3,Db3}\")",
      "chord(\"{G3,C3}\")", "chord(\"{C-2,C4}\")",
    ] {
    assert_true(try_parse(source) is Err(_))
  }
}

///|
test "notation projection retains exact source spans for extended, slash and named-pitch chords" {
  let proj = @mini.project_notation_nodes(
    "chord", "Cm9/G/2 Abmaj7#11@2 {C3,Eb3,G3,Bb3,D4}*2",
  )
  guard proj is Object(fields) && fields.get("nodes") is Some(Array(nodes)) else {
    fail("expected projection nodes")
  }
  let atoms : Array[(String, Int32, Int32, Int32)] = []
  for node in nodes {
    if node is Object(n) &&
      n.get("kind") is Some(String("atom")) &&
      n.get("value") is Some(String(value)) &&
      n.get("from") is Some(Number(from, ..)) &&
      n.get("baseTo") is Some(Number(base_to, ..)) &&
      n.get("end") is Some(Number(end, ..)) {
      atoms.push((value, from.to_int(), base_to.to_int(), end.to_int()))
    }
  }
  @debug.assert_eq(atoms, [
    ("Cm9/G", 0, 5, 7),
    ("Abmaj7#11", 8, 17, 19),
    ("{C3,Eb3,G3,Bb3,D4}", 20, 38, 40),
  ])

  // Euclidean extended chord projects cleanly on its own
  let euclid_proj = @mini.project_notation_nodes("chord", "G7b9#5(3,8)")
  guard euclid_proj is Object(ef) && ef.get("nodes") is Some(Array(enodes)) else {
    fail("expected euclid projection nodes")
  }
  let mut found = false
  for node in enodes {
    if node is Object(n) &&
      n.get("kind") is Some(String("atom")) &&
      n.get("value") is Some(String("G7b9#5")) &&
      n.get("from") is Some(Number(0.0, ..)) &&
      n.get("baseTo") is Some(Number(6.0, ..)) &&
      n.get("end") is Some(Number(11.0, ..)) {
      found = true
    }
  }
  assert_true(found)

  // Dense multi-voice extended chords remain bounded by the query expansion limit
  let over_limit = @mini.project_notation_nodes(
    "chord", "Cm9/G/2 Abmaj7#11@2 {C3,Eb3,G3,Bb3,D4}(3,8)",
  ) catch {
    _ => Json::null()
  }
  assert_true(over_limit is Null)
}

///|
test "prop: time modifiers preserve the chord's constituent pitch set" {
  let chords = [
    "Cm9", "Abmaj7#11", "G7b9#5", "CmMaj9", "Cm6add9", "Cmaj7no5", "Fmaj7/C", "Dbmaj7/C",
    "G/C", "{C3,Eb3,G3,Bb3,D4}", "{48,51,55,58,62}",
  ]
  @qc.quick_check_fn(
    (input : (Int32, Int32, Int32)) => {
      let chord = chords[(input.0 % chords.length()).abs()]
      let repeat = (input.1 % 4).abs() + 1
      let weight = (input.2 % 4).abs() + 1
      match
        (
          try_parse("chord(\"\{chord}\")"),
          try_parse("chord(\"\{chord}@\{weight}*\{repeat}\")"),
        ) {
        (Ok(base_pat), Ok(trans_pat)) =>
          unique_sorted_pitches(query_one_cycle(base_pat)) ==
          unique_sorted_pitches(query_one_cycle(trans_pat))
        _ => false
      }
    },
    max_success=100,
  )
}

///|
test "mini chord diagnostics surface specific harmony conflict reasons" {
  let cases : Array[(String, String)] = [
    ("chord(\"G7b9b9\")", "duplicate chord modifier"),
    ("chord(\"G7b5#5\")", "conflicting chord modifier"),
    ("chord(\"Csus4no3\")", "cannot omit 3rd"),
    ("chord(\"Cm7#9\")", "same pitch class"),
    ("chord(\"{64,60}\")", "strictly ascending"),
  ]
  for entry in cases {
    let (source, expected_fragment) = entry
    let result : Result[_, _] = try @mini.parse(source) catch {
      err => Err(err.to_string())
    } noraise {
      ok => Ok(ok)
    }
    guard result is Err(msg) else { fail("expected error for " + source) }
    assert_true(msg.contains(expected_fragment))
  }
}

///|
test "C6/9 in Mini is C6 slowed by /9 whereas C6add9 is the 6/9 chord" {
  let c6_slow9_events = query_one_cycle(@mini.parse("chord(\"C6/9\")"))
  let explicit_slow9_events = query_one_cycle(
    @mini.parse("chord(\"C6\").slow(9)"),
  )
  @debug.assert_eq(unique_sorted_pitches(c6_slow9_events), [60, 64, 67, 69])
  @debug.assert_eq(
    c6_slow9_events.map(e => (e.whole, e.part)),
    explicit_slow9_events.map(e => (e.whole, e.part)),
  )
  let c6add9_events = query_one_cycle(@mini.parse("chord(\"C6add9\")"))
  @debug.assert_eq(unique_sorted_pitches(c6add9_events), [60, 64, 67, 69, 74])
}

///|
test "note signal-inside-quotes diagnostic works for csaw without s accidental" {
  let result : Result[_, _] = try
    @mini.parse("note(\"csaw.range(0,1)\")")
  catch {
    err => Err(err.to_string())
  } noraise {
    ok => Ok(ok)
  }
  guard result is Err(msg) else { fail("expected error for csaw.range") }
  assert_true(msg.contains("The saw signal is inside the pattern quotes"))
}
