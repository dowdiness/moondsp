///|
test "Event::shift by zero preserves a missing whole span" {
  let event : Event[Int32] = {
    whole: None,
    part: @time.Span(@time.Rational(1L, 3L), @time.Rational(2L, 3L)),
    value: 7,
  }
  let shifted = event.shift(@time.Rational::from_int(0))
  assert_true(shifted.whole is None)
  assert_true(shifted.part == event.part)
  assert_eq(shifted.value, event.value)
}
