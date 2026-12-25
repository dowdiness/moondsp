///|
test "shared DAG compile() memoizes nodes without exponential re-compilation" {
  let leaf = @score.note(60.0)
  let mut phrase = leaf
  for _ in 0..<15 {
    phrase = @score.sequence([phrase, phrase])
  }
  let program = phrase.compile()
  let first_step = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational(1L, 32768L),
  )
  let events = @score.ScoreVM().events(program, during=first_step)
  assert_eq(events.length(), 1)
  assert_eq(events[0].value.note.pitch, 60.0)
}

///|
test "single-element sequence preserves layer grouping and cycle slicing" {
  let a = @score.note(60.0)
  let b = @score.note(67.0)
  assert_eq(@score.sequence([a + b]).events().length(), 2)

  let slow_seq = @score.sequence([@score.note(60.0).slow(2)])
  let two_cycles = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
  )
  assert_eq(slow_seq.events(during=two_cycles).length(), 2)
}
