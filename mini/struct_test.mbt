///|
test ".struct retriggers chord progression on rhythm hits without setting slice controls" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = draft_events(
    @mini.Draft("chord(\"C Am\").struct(\"t ~ t t\")"),
    span=cycle0,
  )
  // C major (3 notes) at [0, 1/4), rest at [1/4, 1/2), Am (3 notes) at [1/2, 3/4) and [3/4, 1).
  assert_eq(events.length(), 9)
  let s0 = @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 4L))
  let s2 = @time.Span(@time.Rational(1L, 2L), @time.Rational(3L, 4L))
  let s3 = @time.Span(@time.Rational(3L, 4L), @time.Rational(1L, 1L))
  for i in 0..<3 {
    assert_eq(events[i].whole, s0)
    assert_eq(events[i].value.controls.get(Begin), None)
    assert_eq(events[i].value.controls.get(End), None)
  }
  for i in 3..<6 {
    assert_eq(events[i].whole, s2)
  }
  for i in 6..<9 {
    assert_eq(events[i].whole, s3)
  }
  let c_pitches = [
    events[0].value.note.pitch,
    events[1].value.note.pitch,
    events[2].value.note.pitch,
  ]
  let am_pitches_1 = [
    events[3].value.note.pitch,
    events[4].value.note.pitch,
    events[5].value.note.pitch,
  ]
  let am_pitches_2 = [
    events[6].value.note.pitch,
    events[7].value.note.pitch,
    events[8].value.note.pitch,
  ]
  assert_true(c_pitches != am_pitches_1)
  assert_eq(am_pitches_1, am_pitches_2)
}

///|
test ".struct supports Euclidean rhythms over pitched melodies" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  // Bjorklund (3,8) = pulses at steps 0, 3, 6 of 8: [0, 1/8), [3/8, 1/2), [6/8, 7/8).
  let events = draft_events(
    @mini.Draft("note(\"C4 E4 G4 B4\").struct(\"t(3,8)\")"),
    span=cycle0,
  )
  assert_eq(events.length(), 3)
  assert_eq(
    events[0].whole,
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 8L)),
  )
  assert_eq(events[0].value.note.pitch, 60.0)
  assert_eq(
    events[1].whole,
    @time.Span(@time.Rational(3L, 8L), @time.Rational(1L, 2L)),
  )
  assert_eq(events[1].value.note.pitch, 64.0)
  assert_eq(
    events[2].whole,
    @time.Span(@time.Rational(3L, 4L), @time.Rational(7L, 8L)),
  )
  assert_eq(events[2].value.note.pitch, 71.0)
}

///|
test ".struct boolean and pulse token aliases produce identical schedules" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let canonical = draft_events(
    @mini.Draft("note(\"C4 E4\").struct(\"t ~ [t ~] t\")"),
    span=cycle0,
  )
  for rhythm in ["true false [1 0] x", "1 0 [x f] T", "X F [TRUE FALSE] 1"] {
    let events = draft_events(
      @mini.Draft("note(\"C4 E4\").struct(\"\{rhythm}\")"),
      span=cycle0,
    )
    assert_eq(
      events.map(ev => (ev.whole, ev.value.note.pitch)),
      canonical.map(ev => (ev.whole, ev.value.note.pitch)),
      msg=rhythm,
    )
  }
}

///|
test ".struct respects rests in base pattern and preserves controls and voice" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = draft_events(
    @mini.Draft("note(\"C4 ~\").s(\"pluck\").gain(0.5).struct(\"t*4\")"),
    span=cycle0,
  )
  // Only the first two quarters overlap C4; the second half of the base pattern is a rest.
  assert_eq(events.length(), 2)
  assert_eq(
    events[0].whole,
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 4L)),
  )
  assert_eq(
    events[1].whole,
    @time.Span(@time.Rational(1L, 4L), @time.Rational(1L, 2L)),
  )
  for ev in events {
    assert_eq(ev.value.note.sound.name(), "pluck")
    assert_eq(ev.value.note.pitch, 60.0)
    assert_eq(ev.value.controls.get(Gain), Some(0.5))
  }
}

///|
test ".struct works inside .every() callbacks" {
  let snap = draft_program(
    @mini.Draft("note(\"C4 E4\").every(2, struct(\"t*4\"))"),
  )
  let c0 = query_program(
    snap,
    @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let c1 = query_program(
    snap,
    @time.Span(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  assert_eq(c0.length(), 4)
  assert_eq(c1.length(), 2)
}

///|
test ".struct rejects invalid step tokens with clear diagnostics" {
  for
    bad in [
      "note(\"C4\").struct(\"bd\")", "note(\"C4\").struct(\"2\")", "note(\"C4\").struct(\"t yes\")",
    ] {
    match compile_text(bad) {
      Ok(_) => fail("expected error for \{bad}")
      Err(err) =>
        assert_true(
          err.to_string().contains("struct() step must be"),
          msg="\{bad}: \{err}",
        )
    }
  }
}

///|
test ".struct preserves inner begin/end sample controls" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = draft_events(
    @mini.Draft("s(\"piano_c4\").begin(0.25).end(0.75).struct(\"t ~ t ~\")"),
    span=cycle0,
  )
  assert_eq(events.length(), 2)
  for ev in events {
    assert_eq(ev.value.controls.get(Begin), Some(0.25))
    assert_eq(ev.value.controls.get(End), Some(0.75))
  }
}

///|
test ".struct supports '-' tie notation for sustained durations" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  // "t - ~ t" == "t@2 ~ t": [0, 1/2), rest [1/2, 3/4), [3/4, 1).
  let tied = draft_events(
    @mini.Draft("note(\"C4 E4\").struct(\"t - ~ t\")"),
    span=cycle0,
  )
  let weighted = draft_events(
    @mini.Draft("note(\"C4 E4\").struct(\"t@2 ~ t\")"),
    span=cycle0,
  )
  assert_eq(tied.length(), 2)
  assert_eq(
    tied.map(ev => (ev.whole, ev.value.note.pitch)),
    weighted.map(ev => (ev.whole, ev.value.note.pitch)),
  )
  assert_eq(
    tied[0].whole,
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 2L)),
  )
  assert_eq(
    tied[1].whole,
    @time.Span(@time.Rational(3L, 4L), @time.Rational(1L, 1L)),
  )

  // Sustained tresillo: [0, 3/8), [3/8, 6/8), [6/8, 1).
  let tresillo = draft_events(
    @mini.Draft("note(\"C4 E4 G4 B4\").struct(\"t - - t - - t -\")"),
    span=cycle0,
  )
  assert_eq(tresillo.length(), 3)
  assert_eq(tresillo.map(ev => (ev.whole, ev.value.note.pitch)), [
    (@time.Span(@time.Rational(0L, 1L), @time.Rational(3L, 8L)), 60.0),
    (@time.Span(@time.Rational(3L, 8L), @time.Rational(3L, 4L)), 64.0),
    (@time.Span(@time.Rational(3L, 4L), @time.Rational(1L, 1L)), 71.0),
  ])

  // Ties inside groups and after rests.
  let grouped = draft_events(
    @mini.Draft("note(\"C4\").struct(\"[t - ~] [~ - t]\")"),
    span=cycle0,
  )
  assert_eq(grouped.length(), 2)
  assert_eq(
    grouped[0].whole,
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 3L)),
  )
  assert_eq(
    grouped[1].whole,
    @time.Span(@time.Rational(5L, 6L), @time.Rational(1L, 1L)),
  )
}

///|
test ".struct rejects invalid '-' tie placements with clear diagnostics" {
  let too_many_ties = "t" + " -".repeat(1024)
  let cases : Array[(String, String)] = [
    ("note(\"C4\").struct(\"- t ~\")", "a tie '-' must follow a step"),
    ("note(\"C4\").struct(\"[- t]\")", "a tie '-' must follow a step"),
    ("note(\"C4\").struct(\"t, - t\")", "a tie '-' must follow a step"),
    ("note(\"C4\").struct(\"t@2 -\")", "cannot combine tie '-' with '@' weight"),
    (
      "note(\"C4\").struct(\"[t ~] -\")", "tie '-' cannot follow a group or modifier",
    ),
    (
      "note(\"C4\").struct(\"t(3,8) -\")", "tie '-' cannot follow a group or modifier",
    ),
    (
      "note(\"C4\").struct(\"t*2 -\")", "tie '-' cannot follow a group or modifier",
    ),
    (
      "note(\"C4\").struct(\"t? -\")", "tie '-' cannot follow a group or modifier",
    ),
    (
      "note(\"C4\").struct(\"\{too_many_ties}\")",
      "step duration with ties must be at most",
    ),
    ("note(\"C4\").struct(\"t-\")", "expected separator between elements"),
  ]
  for entry in cases {
    let (source, expected) = entry
    match compile_text(source) {
      Ok(_) => fail("expected error for \{source}")
      Err(err) =>
        assert_true(err.to_string().contains(expected), msg="\{source}: \{err}")
    }
  }
}
