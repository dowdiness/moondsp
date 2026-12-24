///|
test "Event::shift shifts whole and part spans" {
  let event = @pattern.Pat::pure(7).query(span(0, 1, 1, 2))[0]
  let shifted = event.shift(r(2, 1))
  inspect(
    shifted,
    content=(
      #|{
      #|  whole: Some({ start: 2, end: 3 }),
      #|  part: { start: 2, end: 5/2 },
      #|  value: 7,
      #|}
    ),
  )
}

///|
test "Event::shift by zero preserves event time values" {
  let event = @pattern.Pat::pure(7).query(span(0, 1, 1, 2))[0]
  inspect(
    event.shift(r(0, 1)),
    content=(
      #|{
      #|  whole: Some({ start: 0, end: 1 }),
      #|  part: { start: 0, end: 1/2 },
      #|  value: 7,
      #|}
    ),
  )
}
