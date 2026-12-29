///|
fn check_window() -> @pattern.QueryWindow {
  @pattern.QueryWindow::from_span(@time.Rational(1L, 750L)).unwrap()
}

///|
test "controls within their domain, with gain up to unity, produce no warnings" {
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
    guard draft.check_playback_within(check_window())
      is Ok({ info: playable, .. }) else {
      fail("expected playable: \{source}")
    }
    assert_eq(playable.warnings(), [], msg=source)
  }
}

///|
test "gain above unity warns where it is written and stays accepted" {
  let cases = [
    (
      "s(\"bd ~ sd ~\").gain(1.5)", 15, "gain 1.5 is above unity (1) and may clip",
    ),
    ("s(\"bd\").gain(2.53)", 8, "gain 2.53 is above unity (1) and may clip"),
  ]
  for (source, expected_at, expected_msg) in cases {
    let draft = @mini.Draft(source)
    assert_eq(draft.state().diagnostic(), None, msg=source)
    let warnings = draft.warnings()
    assert_eq(warnings.length(), 1, msg=source)
    assert_eq(warnings[0].at, expected_at, msg=source)
    assert_eq(warnings[0].message, expected_msg, msg=source)
    assert_eq(draft.state().warnings(), warnings, msg=source)
    guard draft.check_playback_within(check_window())
      is Ok({ info: playable, .. }) else {
      fail("expected accepted score: \{source}")
    }
    assert_eq(playable.warnings(), warnings, msg=source)
  }
}

///|
test "a gain above unity warns at each step and at the higher end of a signal" {
  let at_and_text = (source : String) => {
    @mini.Draft(source).warnings().map(warning => (warning.at, warning.message))
  }
  assert_eq(at_and_text("s(\"bd*4\").gain(\"0.5 1.5 0 2\")"), [
    (20, "gain 1.5 is above unity (1) and may clip"),
    (26, "gain 2 is above unity (1) and may clip"),
  ])
  for source in ["sine.range(0.5, 1.5)", "saw.range(1.5, 0.5)"] {
    assert_eq(
      at_and_text("s(\"bd\").gain(\{source})"),
      [(8, "gain 1.5 is above unity (1) and may clip")],
      msg=source,
    )
  }
}

///|
/// A voice cannot play them, so the score is refused where they are written.
test "gain and pan outside their domain are refused, also in steps and signals" {
  let refusal = (source : String) => {
    guard @mini.Draft(source).state().diagnostic() is Some({ problem, .. }) else {
      return "accepted"
    }
    problem.message()
  }
  let gain = "gain() expects a value of 0 or more"
  let pan = "pan() expects a value from -1 to 1"
  for
    call, expected in {
      "gain(-0.5)": gain,
      "gain(\"0.5 -0.2\")": gain,
      "gain(sine.range(0.5, -0.5))": gain,
      "every(2, gain(-1))": gain,
      "pan(2)": pan,
      "pan(-1.01)": pan,
      "pan(\"0 -2\")": pan,
      "pan(sine.range(-1.2, 1.2))": pan,
      "jux(pan(-2))": pan,
    } {
    assert_eq(refusal("s(\"bd\").\{call}"), expected, msg=call)
  }
}

///|
test "warnings in let bindings are reported once, and work in dollar stacks and songs" {
  let with_let = "let k = s(\"bd\").gain(1.5);\nstack(k, k)"
  let draft_let = @mini.Draft(with_let)
  assert_eq(draft_let.warnings().length(), 1)
  assert_eq(draft_let.warnings()[0].at, 16)

  let dollar = "$: s(\"bd\").gain(1.5)\n$: note(\"C4\").gain(2)"
  let draft_dollar = @mini.Draft(dollar)
  assert_eq(draft_dollar.warnings().length(), 2)
  assert_eq(draft_dollar.warnings()[0].at, 11)
  assert_eq(draft_dollar.warnings()[1].at, 35)

  let song = "song(section(\"a\", 4, s(\"bd\").gain(1.5)), part(\"p\", \"a\"))"
  let draft_song = @mini.Draft(song)
  assert_eq(draft_song.warnings().length(), 1)
  assert_eq(draft_song.warnings()[0].at, 29)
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
