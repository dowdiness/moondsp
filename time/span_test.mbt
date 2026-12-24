///|
test "Span basic operations, overlap, shift, and Show" {
  let a = @time.Span::cycles(0, 2)
  let b = @time.Span(@time.Rational(1L, 2L), @time.Rational(5L, 2L))
  assert_false(a.is_empty())
  assert_eq(a.length(), @time.Rational::from_int(2))
  assert_true(a.contains(@time.Rational::zero()))
  assert_true(a.contains(@time.Rational(3L, 2L)))
  assert_false(a.contains(@time.Rational::from_int(2)))
  assert_eq(
    a.overlap(b),
    Some(@time.Span(@time.Rational(1L, 2L), @time.Rational::from_int(2))),
  )
  assert_eq(a.overlap(@time.Span::cycles(2, 4)), None)
  assert_eq(
    a.shift(@time.Rational(1L, 4L)),
    @time.Span(@time.Rational(1L, 4L), @time.Rational(9L, 4L)),
  )
  assert_eq("\{b}", "[1/2, 5/2)")
  assert_true(@time.Span::cycles(2, 2).is_empty())
  assert_true(@time.Span::cycles(3, 1).is_empty())
}

///|
test "Span::each_cycle and whole_cycles clip to whole-cycle boundaries" {
  let span = @time.Span(@time.Rational(1L, 2L), @time.Rational(5L, 2L))
  assert_eq(span.whole_cycles(), [
    @time.Span(@time.Rational(1L, 2L), @time.Rational::one()),
    @time.Span::cycles(1, 2),
    @time.Span(@time.Rational::from_int(2), @time.Rational(5L, 2L)),
  ])
  assert_eq(@time.Span::cycles(2, 2).whole_cycles(), [])
  // Error-polymorphic `raise?` works with a raising callback.
  let mut visited = 0
  let raised = try {
    span.each_cycle(slice => {
      visited = visited + 1
      if slice.start >= @time.Rational::one() {
        raise @time.RationalError::Overflow
      }
    })
    false
  } catch {
    @time.RationalError::Overflow => true
    _ => false
  }
  assert_true(raised)
  assert_eq(visited, 2)
}

///|
test "Rational::fract satisfies floor + fract == self across signs" {
  for
    case in [
      (@time.Rational::zero(), @time.Rational::zero()),
      (@time.Rational::from_int(3), @time.Rational::zero()),
      (@time.Rational::from_int(-3), @time.Rational::zero()),
      (@time.Rational(7L, 4L), @time.Rational(3L, 4L)),
      (@time.Rational(-1L, 4L), @time.Rational(3L, 4L)),
      (@time.Rational(-7L, 4L), @time.Rational(1L, 4L)),
    ] {
    let (value, expected_fract) = case
    let phase = value.fract()
    assert_eq(phase, expected_fract)
    assert_true(
      phase >= @time.Rational::zero() && phase < @time.Rational::one(),
    )
    assert_eq(@time.Rational::from_int64(value.floor()) + phase, value)
  }
}

///|
test "CycleCount, CycleLoop, Default, Compare, and error Show" {
  let one : @time.CycleCount = Default::default()
  let two = @time.CycleCount(2)
  assert_eq(one.count, 1)
  assert_true(one < two)
  assert_eq("\{two}", "2")

  let zero : @time.Rational = Default::default()
  assert_eq(zero, @time.Rational::zero())

  let loop_a = @time.CycleLoop(2, cycles=two)
  assert_eq(loop_a.start, 2)
  assert_eq(loop_a.end(), 4)
  assert_eq(loop_a.to_span(), @time.Span::cycles(2, 4))
  assert_eq("\{loop_a}", "[2, 4)")

  assert_eq("\{@time.RationalError::Overflow}", "rational overflow")
  assert_eq("\{@time.RationalError::DivisionByZero}", "division by zero")
  assert_eq("\{@time.RationalError::NonPositive}", "non-positive rational")
  let count_msg = try {
    let _ = @time.CycleCount(0)
    ""
  } catch {
    err => "\{err}"
  }
  assert_eq(count_msg, "cycle count must be positive")
  let loop_msg = try {
    let _ = @time.CycleLoop(-1)
    ""
  } catch {
    err => "\{err}"
  }
  assert_eq(loop_msg, "cycle loop start must be non-negative")
}

///|
test "Span::length returns zero for empty or inverted spans" {
  assert_eq(@time.Span::cycles(2, 2).length(), @time.Rational::zero())
  assert_eq(@time.Span::cycles(5, 2).length(), @time.Rational::zero())
  let inverted = @time.Span(
    @time.Rational(9223372036854775807L, 1L),
    @time.Rational(-9223372036854775808L, 1L),
  )
  assert_eq(inverted.length(), @time.Rational::zero())
}

///|
test "CycleLoop::end widens to Int64 without Int32 wraparound" {
  let near_max = @time.CycleLoop(2147483647, cycles=@time.CycleCount(2))
  assert_eq(near_max.end(), 2147483649L)
  assert_eq(
    near_max.to_span(),
    @time.Span(
      @time.Rational::from_int64(2147483647L),
      @time.Rational::from_int64(2147483649L),
    ),
  )
}
