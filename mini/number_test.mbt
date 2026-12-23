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
    for source in ["s(\"bd\").gain(\{text})", "s(\"bd\").gain(\"\{text}\")"] {
      let events = @mini.parse(source).events()
      assert_eq(events.length(), 1)
      assert_eq(events[0].value.controls.get(Gain), Some(value), msg=source)
    }
  }
}

///|
test "a number past the range of a Double is refused, not a crash" {
  let digits = "9".repeat(400)
  for
    source in [
      "s(\"bd\").gain(\{digits})",
      "s(\"bd\").gain(\"-\{digits}\")",
      "note(\"\{digits}\")",
    ] {
    let refused = try @mini.parse(source) catch {
      Mistake(_) => true
      _ => false
    } noraise {
      _ => false
    }
    assert_true(refused, msg=source)
  }
}

///|
test "a signal range reaches exactly the written ends" {
  for
    case in [
      ("-0.97,1.15", "pan signal reaches 1.15, "),
      ("-1,1.2", "pan signal reaches 1.2, "),
      // Composed ranges are computed, and read without a stray last digit.
      ("0,1).range(0.7,1.1).range(-0.1,1.3", "pan signal reaches 1.44, "),
      // Just past the edge is still said to be past it.
      ("0,1.0000000000000002", "pan signal reaches 1.0000000000000002, "),
    ] {
    let (range, text) = case
    let warnings = @mini.Draft("s(\"bd\").pan(sine.range(\{range}))").warnings()
    assert_eq(warnings.length(), 1)
    assert_true(
      warnings[0].message().has_prefix(text),
      msg=warnings[0].message(),
    )
  }
}

///|
test "an infinite tempo is refused where it is written" {
  let digits = "9".repeat(400)
  try
    @mini.parse_song(
      "song(bpm(\{digits}), section(\"a\", 1, s(\"bd\")), part(\"p\", \"a\"))",
    )
  catch {
    Mistake(_, message) => assert_true(message.has_prefix("bpm() requires"))
    problem => raise problem
  } noraise {
    _ => fail("accepted an infinite tempo")
  }
}
