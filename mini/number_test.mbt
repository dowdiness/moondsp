///|
test "a decimal number in a score is the nearest Double" {
  for
    case in [
      ("1.15", 1.15),
      ("0.01", 0.01),
      ("0.07", 0.07),
      ("2.675", 2.675),
      ("-0.29", -0.29),
      (".57", 0.57),
      ("3.", 3.0),
      ("007", 7.0),
      ("0.1234567890123456789", 0.1234567890123456789),
    ] {
    let (text, value) = case
    // A method argument and a quoted control pattern have separate readers.
    for source in ["s(\"bd\").speed(\{text})", "s(\"bd\").speed(\"\{text}\")"] {
      let events = @mini.parse(source).events()
      assert_eq(events.length(), 1)
      assert_eq(events[0].value.controls.get(Speed), Some(value), msg=source)
    }
  }
}

///|
test "a number past the range of a Double is refused where it is written" {
  let digits = "9".repeat(400)
  for
    case in [
      ("s(\"bd\").gain(\{digits})", 13),
      ("s(\"bd\").gain(-\{digits})", 13),
      ("s(\"bd\").gain(\"1 \{digits}\")", 16),
      ("note(\"60 \{digits}\")", 9),
      ("bpm(\{digits}); s(\"bd\")", 4),
    ] {
    let (source, at) = case
    assert_eq(
      @mini.Draft(source)
      .state()
      .diagnostic()
      .map(d => (d.problem.at(), d.problem.message())),
      Some((Some(at), "number is too large")),
      msg=source,
    )
  }
}

///|
test "a warning gives the written end of a signal range" {
  for
    case in [
      ("0.97,1.15", "gain 1.15 "),
      ("1.2,0", "gain 1.2 "),
      // Just above unity is still said to be above it.
      ("0,1.0000000000000002", "gain 1.0000000000000002 "),
    ] {
    let (range, text) = case
    let warnings = @mini.Draft("s(\"bd\").gain(sine.range(\{range}))").warnings()
    assert_eq(warnings.length(), 1)
    assert_true(warnings[0].message.has_prefix(text), msg=warnings[0].message)
  }
}

///|
test "a composed signal range keeps its admitted ends, and a finite width" {
  // The upper end is 0.85 + 0.05 * 3, which is in room()'s domain.
  let accepted = "s(\"bd\").room(sine.range(0,3).range(0.85,0.9))"
  assert_eq(@mini.Draft(accepted).state().diagnostic(), None)
  let large = "9".repeat(308)
  for
    case in [
      ("range(-\{large},\{large})", 18),
      // Each range is narrow enough alone.
      ("range(-1,1).range(0,\{large})", 30),
      ("range(0,\{large}).range(0,\{large})", 336),
    ] {
    let (range, at) = case
    assert_eq(
      @mini.Draft("s(\"bd\").gain(sine.\{range})")
      .state()
      .diagnostic()
      .map(d => (d.problem.at(), d.problem.message())),
      Some((Some(at), "range() is too wide")),
    )
  }
}
