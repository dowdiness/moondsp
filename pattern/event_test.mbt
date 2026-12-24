///|
test "Event::shift shifts whole and part spans" {
  let event = @pattern.Pat::pure(7).query(span(0, 1, 1, 2))[0]
  let shifted = event.shift(r(2, 1))
  inspect(
    shifted,
    content=(
      #|{
      #|  whole: Some({ begin: 2, end_: 3 }),
      #|  part: { begin: 2, end_: 5/2 },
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
      #|  whole: Some({ begin: 0, end_: 1 }),
      #|  part: { begin: 0, end_: 1/2 },
      #|  value: 7,
      #|}
    ),
  )
}
