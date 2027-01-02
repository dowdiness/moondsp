///|
test "a budget window reads as a moment, or without fractions and covering its ends" {
  let at = (num, den) => @time.Rational(num, den)
  for
    case in [
      (at(0L, 1L), at(4L, 1L), "in cycles 0..4"),
      (at(4L, 1L), at(5L, 1L), "in cycles 4..5"),
      // A block that crosses the start of cycle 80.
      (at(14399L, 180L), at(14401L, 180L), "around cycle 80"),
      (at(12249L, 1000L), at(12251L, 1000L), "around cycle 12.25"),
      (at(1L, 4L), at(3L, 8L), "in cycles 0..1"),
      (at(4L, 1L), at(17L, 4L), "in cycles 4..5"),
      (at(15L, 4L), at(4L, 1L), "in cycles 3..4"),
      (at(1L, 4L), at(5L, 4L), "in cycles 0..2"),
      (at(7L, 2L), at(17L, 2L), "in cycles 3..9"),
      (at(-1L, 2L), at(1L, 1L), "in cycles -1..1"),
    ] {
    let (start, end, text) = case
    let detail = @song.BudgetUse(
      budget=QueryCalls,
      usage=Measured(2.0),
      limit=1.0,
      window=@time.Span(start, end),
    )
    assert_true("\{detail}".contains(text))
  }
}
