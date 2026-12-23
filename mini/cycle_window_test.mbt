///|
test "a cycle window reads without fractions and always covers its exact ends" {
  let at = (num, den) => @time.Rational(num, den)
  for
    case in [
      (at(0L, 1L), at(4L, 1L), "in cycles 0..4"),
      (at(4L, 1L), at(5L, 1L), "in cycles 4..5"),
      // A block that crosses the start of cycle 80.
      (at(14399L, 180L), at(14401L, 180L), "around cycle 80"),
      (at(1L, 4L), at(3L, 8L), "in cycle 0"),
      (at(4L, 1L), at(17L, 4L), "in cycle 4"),
      (at(15L, 4L), at(4L, 1L), "in cycle 3"),
      (at(1L, 4L), at(5L, 4L), "in cycles 0..2"),
      (at(7L, 2L), at(17L, 2L), "in cycles 3..9"),
      // The distance between the ends is past the range of Int64.
      (
        at(-1L, 2L),
        at(9223372036854775807L, 1L),
        "in cycles -1..9223372036854775807",
      ),
    ] {
    let (start, end, text) = case
    assert_eq("\{@mini.CycleWindow(start~, end~)}", text)
  }
}

///|
test "a cycle window's JSON keeps the exact ends" {
  let window = @mini.CycleWindow(
    start=@time.Rational(14399L, 180L),
    end=@time.Rational(14401L, 180L),
  )
  @debug.assert_eq(Json(window), { "start": "14399/180", "end": "14401/180" })
}
