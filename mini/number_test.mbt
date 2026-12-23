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
