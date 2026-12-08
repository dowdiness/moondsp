///|
test "gate shortens notes without moving onsets or pattern period" {
  let pat = @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)]).gate(
    gate_of(2L, 5L),
  )
  let events = pat.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(events.length(), 2)
  assert_eq(events[0].whole.unwrap().begin, @time.Rational(0L, 1L))
  assert_eq(events[0].whole.unwrap().end_, @time.Rational(1L, 5L))
  assert_eq(events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
  assert_eq(events[1].whole.unwrap().end_, @time.Rational(7L, 10L))
  assert_eq(
    pat.entry_period().map(p => p.cycles()),
    Some(@time.Rational::from_int(1)),
  )
}

///|
test "gate removes the silent tail from later queries" {
  let pat = @pattern.Pat::pure(1).gate(gate_of(2L, 5L))
  let tail = pat.query(
    @pattern.TimeSpan(@time.Rational(1L, 2L), @time.Rational::from_int(1)),
  )
  assert_eq(tail.length(), 0)
}

///|
test "gate keeps high-precision events valid in later cycles" {
  let pat = @pattern.Pat::pure(1).gate(
    gate_of(123456789012345679L, 1000000000000000000L),
  )
  let events = pat.query(
    @pattern.TimeSpan(
      @time.Rational::from_int(10),
      @time.Rational::from_int(11),
    ),
  )
  assert_eq(events.length(), 1)
  let whole = events[0].whole.unwrap()
  assert_eq(whole.end_, @time.Rational(10123456789L, 1000000000L))
}

///|
test "GateFraction::new rejects fractions outside the closed unit interval" {
  assert_eq(@pattern.GateFraction::new(@time.Rational(-1L, 2L)), None)
  assert_eq(@pattern.GateFraction::new(@time.Rational::from_int(2)), None)
  assert_eq(
    @pattern.GateFraction::new(@time.Rational::from_int(1)).map(gate => {
      gate.fraction()
    }),
    Some(@time.Rational::from_int(1)),
  )
}
