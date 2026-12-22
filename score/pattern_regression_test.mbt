///|
test "shared DAG snapshot() memoizes nodes without exponential re-lowering" {
  let leaf = @score.note(60.0)
  let mut phrase = leaf
  for _ in 0..<15 {
    phrase = @score.sequence([phrase, phrase])
  }
  let snap1 = phrase.snapshot()
  let snap2 = phrase.snapshot()
  assert_eq(snap1.entries().length(), 1)
  assert_true(physical_equal(snap1, snap2))
  // `leaf.snapshot()` caches its own lowered snapshot across repeated calls.
  assert_true(physical_equal(leaf.snapshot(), leaf.snapshot()))
}

///|
test "single-element sequence preserves layer grouping and cycle slicing" {
  let a = @score.note(60.0)
  let b = @score.note(67.0)
  assert_eq(@score.sequence([a + b]).snapshot().entries().length(), 1)

  let slow_seq = @score.sequence([@score.note(60.0).slow(2)])
  let two_cycles = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
  )
  assert_eq(slow_seq.events(during=two_cycles).length(), 2)
}
