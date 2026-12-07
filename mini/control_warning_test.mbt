///|
fn check_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@pattern.Rational(1L, 750L)).unwrap()
}

///|
test "in-range gain, pan, and other controls produce no warnings" {
  let clean_scores = [
    "s(\"bd ~ sd ~\").gain(0)", "s(\"bd ~ sd ~\").gain(0.5)", "s(\"bd ~ sd ~\").gain(1)",
    "s(\"bd ~ sd ~\").gain(-0.0)", "s(\"bd*4\").gain(\"0 0.5 1\")", "s(\"bd\").gain(sine)",
    "s(\"bd\").gain(ramp.range(1, 0))", "s(\"bd\").fadeIn(2).fadeOut(4)", "note(\"C4 E4\").pan(-1)",
    "note(\"C4 E4\").pan(0)", "note(\"C4 E4\").pan(1)", "note(\"C4 E4\").pan(\"-1 0 1\")",
    "note(\"C4 E4\").pan(sine)", "note(\"C4 E4\").pan(sine.range(-1, 1))", "note(\"C4 E4\").pan(saw.range(1, -1))",
    "note(\"C4\").s(\"piano_c4\").room(0.5).begin(0.1).end(0.9).attack(0.01).hold(0.1).release(0.2).lpf(1200, 2).hpf(80).speed(-2)",
  ]
  for source in clean_scores {
    let draft = @mini.Draft(source)
    assert_eq(draft.state().diagnostic(), None, msg=source)
    assert_eq(draft.warnings(), [], msg=source)
    assert_eq(draft.state().warnings(), [], msg=source)
    guard draft.check_playback_within(check_window()) is Ok(playable) else {
      fail("expected playable: \{source}")
    }
    assert_eq(playable.warnings(), [], msg=source)
  }
}

///|
test "out-of-range scalar gain and pan produce positioned warnings and stay accepted" {
  let cases = [
    (
      "s(\"bd ~ sd ~\").gain(1.5)", 15, "gain 1.5 is above unity (1) and may clip",
    ),
    ("s(\"bd\").gain(2.53)", 8, "gain 2.53 is above unity (1) and may clip"),
    (
      "s(\"bd\").gain(-0.5)", 8, "gain -0.5 is below 0; voices reject negative gain",
    ),
    (
      "note(\"D5 F5 A5 G5\").s(\"piano_c4\").pan(2)", 34, "pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
    ),
    (
      "note(\"C4\").pan(-1.5)", 11, "pan -1.5 is past the left edge (-1); voices reject pan outside -1 to 1",
    ),
  ]
  for entry in cases {
    let (source, expected_at, expected_msg) = entry
    let draft = @mini.Draft(source)
    assert_eq(draft.state().diagnostic(), None, msg=source)
    let warnings = draft.warnings()
    assert_eq(warnings.length(), 1, msg=source)
    assert_eq(warnings[0].at(), expected_at, msg=source)
    assert_eq(warnings[0].message(), expected_msg, msg=source)
    assert_eq(draft.state().warnings(), warnings, msg=source)
    guard draft.check_playback_within(check_window()) is Ok(playable) else {
      fail("expected accepted score: \{source}")
    }
    assert_eq(playable.warnings(), warnings, msg=source)
  }
}

///|
test "quoted control patterns warn at each out-of-range step offset" {
  let source = "s(\"bd*4\").gain(\"0.5 1.5 -0.2 1\")"
  let draft = @mini.Draft(source)
  assert_eq(draft.state().diagnostic(), None)
  let warnings = draft.warnings()
  assert_eq(warnings.length(), 2)
  assert_eq(warnings[0].at(), 20)
  assert_eq(warnings[0].message(), "gain 1.5 is above unity (1) and may clip")
  assert_eq(warnings[1].at(), 24)
  assert_eq(
    warnings[1].message(),
    "gain -0.2 is below 0; voices reject negative gain",
  )

  let pan_source = "s(\"bd*4\").pan(\"-2 -1 0 1 2\")"
  let pan_draft = @mini.Draft(pan_source)
  let pan_warnings = pan_draft.warnings()
  assert_eq(pan_warnings.length(), 2)
  assert_eq(pan_warnings[0].at(), 15)
  assert_eq(
    pan_warnings[0].message(),
    "pan -2 is past the left edge (-1); voices reject pan outside -1 to 1",
  )
  assert_eq(pan_warnings[1].at(), 25)
  assert_eq(
    pan_warnings[1].message(),
    "pan 2 is past the right edge (1); voices reject pan outside -1 to 1",
  )
}

///|
test "out-of-range signal ranges warn regardless of endpoint order" {
  let cases = [
    (
      "note(\"C4\").pan(sine.range(-2, 0))", 11, "pan signal reaches -2, past the left edge (-1); voices reject pan outside -1 to 1",
    ),
    (
      "note(\"C4\").pan(sine.range(0, 2))", 11, "pan signal reaches 2, past the right edge (1); voices reject pan outside -1 to 1",
    ),
    (
      "note(\"C4\").pan(saw.range(2, -2))", 11, "pan signal range -2 to 2 exceeds -1 to 1; voices reject pan outside -1 to 1",
    ),
    (
      "s(\"bd\").gain(sine.range(-0.5, 0.5))", 8, "gain signal reaches -0.5, below 0; voices reject negative gain",
    ),
    (
      "s(\"bd\").gain(sine.range(0.5, 1.5))", 8, "gain signal reaches 1.5, above unity (1) and may clip",
    ),
    (
      "s(\"bd\").gain(saw.range(2, -1))", 8, "gain signal range -1 to 2 exceeds 0 to 1; voices reject negative gain and values above unity may clip",
    ),
  ]
  for entry in cases {
    let (source, expected_at, expected_msg) = entry
    let draft = @mini.Draft(source)
    assert_eq(draft.state().diagnostic(), None, msg=source)
    let warnings = draft.warnings()
    assert_eq(warnings.length(), 1, msg=source)
    assert_eq(warnings[0].at(), expected_at, msg=source)
    assert_eq(warnings[0].message(), expected_msg, msg=source)
  }
}

///|
test "warnings in let bindings are reported once, and work in dollar stacks and songs" {
  let with_let = "let k = s(\"bd\").gain(1.5);\nstack(k, k)"
  let draft_let = @mini.Draft(with_let)
  assert_eq(draft_let.warnings().length(), 1)
  assert_eq(draft_let.warnings()[0].at(), 16)

  let dollar = "$: s(\"bd\").gain(1.5)\n$: note(\"C4\").pan(2)"
  let draft_dollar = @mini.Draft(dollar)
  assert_eq(draft_dollar.warnings().length(), 2)
  assert_eq(draft_dollar.warnings()[0].at(), 11)
  assert_eq(draft_dollar.warnings()[1].at(), 35)

  let song = "song(section(\"a\", 4, s(\"bd\").gain(1.5)), part(\"p\", \"a\"))"
  let draft_song = @mini.Draft(song)
  assert_eq(draft_song.warnings().length(), 1)
  assert_eq(draft_song.warnings()[0].at(), 29)
  assert_true(draft_song.check_playback_within(check_window()) is Ok(_))
}

///|
test "live draft edits update warnings and unparsable drafts report none" {
  let draft = @mini.Draft("s(\"bd\").gain(1.5)")
  assert_eq(draft.warnings().length(), 1)

  let v1 = draft.state().version()
  guard draft.edit(
      @mini.EditTransaction(base=v1, edits=[
        @mini.TextEdit(from=13, to=16, inserted="0.8"),
      ]),
    )
    is Ok(state) else {
    fail("expected valid edit")
  }
  assert_eq(state.warnings(), [])
  assert_eq(draft.warnings(), [])

  let broken = @mini.Draft("s(\"bd\").gain(1.5")
  assert_true(broken.state().diagnostic() is Some(_))
  assert_eq(broken.warnings(), [])
  assert_eq(broken.state().warnings(), [])
}
