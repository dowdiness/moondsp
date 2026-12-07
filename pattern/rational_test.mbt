///|
fn r(num : Int32, den : Int32) -> @pattern.Rational {
  @pattern.Rational(num.to_int64(), den.to_int64())
}

///|
test "simplification: 6/4 -> 3/2" {
  let rat = r(6, 4)
  inspect(
    rat,
    content=(
      #|{ num: 3, den: 2 }
    ),
  )
}

///|
test "simplification: 2/4 -> 1/2" {
  let rat = r(2, 4)
  inspect(
    rat,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "negative denominator normalization" {
  let rat = @pattern.Rational(3L, -4L)
  inspect(
    rat,
    content=(
      #|{ num: -3, den: 4 }
    ),
  )
}

///|
test "negative denominator normalization: -3/-4 -> 3/4" {
  let rat = @pattern.Rational(-3L, -4L)
  inspect(
    rat,
    content=(
      #|{ num: 3, den: 4 }
    ),
  )
}

///|
test "add: 1/2 + 1/3 = 5/6" {
  let result = r(1, 2) + r(1, 3)
  inspect(
    result,
    content=(
      #|{ num: 5, den: 6 }
    ),
  )
}

///|
test "sub: 3/4 - 1/4 = 1/2" {
  let result = r(3, 4) - r(1, 4)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "mul: 2/3 * 3/4 = 1/2" {
  let result = r(2, 3) * r(3, 4)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "div: 3/4 / 3/2 = 1/2" {
  let result = r(3, 4) / r(3, 2)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "compare: 1/2 < 2/3" {
  let a = r(1, 2)
  let b = r(2, 3)
  assert_true(a < b)
  assert_true(b > a)
}

///|
test "compare: 2/4 == 1/2" {
  let a = r(2, 4)
  let b = r(1, 2)
  assert_true(a == b)
  assert_true(a.compare(b) == 0)
}

///|
test "floor: positive 7/4 = 1" {
  let result = r(7, 4).floor()
  inspect(result, content="1")
}

///|
test "floor: positive exact 4/2 = 2" {
  let result = r(4, 2).floor()
  inspect(result, content="2")
}

///|
test "floor: negative -7/4 = -2" {
  let result = r(-7, 4).floor()
  inspect(result, content="-2")
}

///|
test "floor: negative -4/4 = -1" {
  let result = r(-4, 4).floor()
  inspect(result, content="-1")
}

///|
test "from_int: 5 -> 5/1" {
  let rat = @pattern.Rational::from_int(5)
  inspect(
    rat,
    content=(
      #|{ num: 5, den: 1 }
    ),
  )
}

///|
test "to_double: 1/4 = 0.25" {
  let d = r(1, 4).to_double()
  inspect(d, content="0.25")
}

///|
test "panic zero denominator" {
  ignore(@pattern.Rational(1L, 0L))
}

///|
test "large clock fractions cancel shared factors before arithmetic" {
  let n = 1234567890121L
  let d = 22500000L
  let a = @pattern.Rational(n, d)
  assert_true(a + a == @pattern.Rational(n * 2L, d))
  assert_true(a - @pattern.Rational(-n, d) == @pattern.Rational(n * 2L, d))
  assert_true(a * @pattern.Rational(d, 7L) == @pattern.Rational(n, 7L))
  assert_true(a / @pattern.Rational(1L, d) == @pattern.Rational(n, 1L))
}

///|
test "comparison and floor do not overflow intermediate products" {
  let n = 9223372036854775807L
  let a = @pattern.Rational(n, 3L)
  let b = @pattern.Rational(n, 4L)
  assert_true(a > b)
  assert_true(@pattern.Rational(-n, 3L) < @pattern.Rational(-n, 4L))
  assert_eq(@pattern.Rational(-n, 3L).floor(), -3074457345618258603L)
}

///|
test "rational identities preserve large negative normalized values" {
  let value = @pattern.Rational(-9223372036854775807L, 7L)
  let zero = @pattern.Rational::from_int(0)
  let one = @pattern.Rational::from_int(1)
  assert_true(value + zero == value)
  assert_true(value - zero == value)
  assert_true(value * one == value)
  assert_true(value / one == value)
  assert_true(zero + value == value)
}

///|
test "panic division by zero rational" {
  ignore(@pattern.Rational::from_int(3) / @pattern.Rational::from_int(0))
}

///|
test "Rational::lcm returns None for zero or negative fractions" {
  let zero = @pattern.Rational::from_int(0)
  let half = r(1, 2)
  let third = r(1, 3)
  let neg_half = r(-1, 2)
  assert_eq(zero.lcm(zero), None)
  assert_eq(zero.lcm(half), None)
  assert_eq(half.lcm(zero), None)
  assert_eq(neg_half.lcm(third), None)
  assert_eq(half.lcm(neg_half), None)
  assert_eq(half.lcm(third), Some(r(1, 1)))
}

///|
test "Rational gcd handles Int64::min_value safely" {
  let min_val = -9223372036854775808L
  assert_eq(@pattern.Rational(0L, min_val), @pattern.Rational(0L, 1L))
  assert_eq(@pattern.Rational(min_val, min_val), @pattern.Rational(1L, 1L))
  let half_min = @pattern.Rational(min_val, 2L)
  assert_eq(half_min, @pattern.Rational(-4611686018427387904L, 1L))
  assert_eq(
    @pattern.Rational(min_val, -2L),
    @pattern.Rational(4611686018427387904L, 1L),
  )
  assert_eq(
    @pattern.Rational(2L, min_val),
    @pattern.Rational(-1L, 4611686018427387904L),
  )
  assert_eq(
    @pattern.Rational(-2L, min_val),
    @pattern.Rational(1L, 4611686018427387904L),
  )
  let sixth_min = @pattern.Rational(min_val, 6L)
  assert_eq(sixth_min, @pattern.Rational(-4611686018427387904L, 3L))
  let third_min = @pattern.Rational(min_val, 3L)
  assert_eq(third_min.num, min_val)
  assert_eq(third_min.den, 3L)
  assert_eq(
    @pattern.Rational(min_val, 1L) / @pattern.Rational(min_val, 1L),
    @pattern.Rational(1L, 1L),
  )
  assert_eq(
    @pattern.Rational(2L, 1L) / @pattern.Rational(min_val, 1L),
    @pattern.Rational(-1L, 4611686018427387904L),
  )
}

///|
test "panic Rational(1, Int64::min_value) overflow" {
  ignore(@pattern.Rational(1L, -9223372036854775808L))
}

///|
test "panic Rational(-1, Int64::min_value) overflow" {
  ignore(@pattern.Rational(-1L, -9223372036854775808L))
}

///|
test "panic Rational(Int64::min_value, -1) overflow" {
  ignore(@pattern.Rational(-9223372036854775808L, -1L))
}

///|
test "panic Rational division by Int64::min_value overflow" {
  ignore(
    @pattern.Rational(1L, 1L) / @pattern.Rational(-9223372036854775808L, 1L),
  )
}

///|
test "panic Rational division Int64::min_value by -1 overflow" {
  ignore(
    @pattern.Rational(-9223372036854775808L, 1L) / @pattern.Rational(-1L, 1L),
  )
}
