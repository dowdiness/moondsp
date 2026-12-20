///|
fn r(num : Int32, den : Int32) -> @time.Rational {
  @time.Rational(num.to_int64(), den.to_int64())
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
  let rat = @time.Rational(3L, -4L)
  inspect(
    rat,
    content=(
      #|{ num: -3, den: 4 }
    ),
  )
}

///|
test "negative denominator normalization: -3/-4 -> 3/4" {
  let rat = @time.Rational(-3L, -4L)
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
  let rat = @time.Rational::from_int(5)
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
  ignore(@time.Rational(1L, 0L))
}

///|
test "large clock fractions cancel shared factors before arithmetic" {
  let n = 1234567890121L
  let d = 22500000L
  let a = @time.Rational(n, d)
  assert_true(a + a == @time.Rational(n * 2L, d))
  assert_true(a - @time.Rational(-n, d) == @time.Rational(n * 2L, d))
  assert_true(a * @time.Rational(d, 7L) == @time.Rational(n, 7L))
  assert_true(a / @time.Rational(1L, d) == @time.Rational(n, 1L))
}

///|
test "comparison and floor do not overflow intermediate products" {
  let n = 9223372036854775807L
  let a = @time.Rational(n, 3L)
  let b = @time.Rational(n, 4L)
  assert_true(a > b)
  assert_true(@time.Rational(-n, 3L) < @time.Rational(-n, 4L))
  assert_eq(@time.Rational(-n, 3L).floor(), -3074457345618258603L)
}

///|
test "rational identities preserve large negative normalized values" {
  let value = @time.Rational(-9223372036854775807L, 7L)
  let zero = @time.Rational::from_int(0)
  let one = @time.Rational::from_int(1)
  assert_true(value + zero == value)
  assert_true(value - zero == value)
  assert_true(value * one == value)
  assert_true(value / one == value)
  assert_true(zero + value == value)
}

///|
test "panic division by zero rational" {
  ignore(@time.Rational::from_int(3) / @time.Rational::from_int(0))
}

///|
#derive(Debug)
priv struct SmallRational(@time.Rational)

///|
impl @cqc.Arbitrary for SmallRational with fn arbitrary(size, rs) {
  @cqc.int_range(-11, 11, inclusive=true)
  .zip_with(@cqc.int_range(1, 12, inclusive=true), (n, d) => {
    SmallRational(@time.Rational(n.to_int64(), d.to_int64()))
  })
  .run(size, rs)
}

///|
impl @cqc.Shrink for SmallRational with fn shrink(self) {
  @cqc.Shrink::shrink((self.0.num, self.0.den))
  .filter(t => t.1 >= 1L)
  .map(t => SmallRational(@time.Rational(t.0, t.1)))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct SmallRationalPair {
  a : SmallRational
  b : SmallRational
}

///|
test "Rational::lcm returns None for zero or negative fractions" {
  fn gcd_i64(x : Int64, y : Int64) -> Int64 {
    let mut a = x
    let mut b = y
    while b != 0L {
      let r = a % b
      a = b
      b = r
    }
    a
  }

  @cqc.check(
    (p : SmallRationalPair) => {
      let a = p.a.0
      let b = p.b.0
      if a.num <= 0L || b.num <= 0L {
        assert_eq(a.lcm(b), None)
      } else {
        guard a.lcm(b) is Some(l) else { fail("expected Some(lcm)") }
        assert_true(l.num > 0L)
        let qa = l / a
        let qb = l / b
        assert_eq(qa.den, 1L)
        assert_eq(qb.den, 1L)
        assert_eq(gcd_i64(qa.num, qb.num), 1L)
      }
      true
    },
    observe=p => {
      [
        @cqc.classify(p.a.0.num == 0L || p.b.0.num == 0L, "zero"),
        @cqc.classify(p.a.0.num < 0L || p.b.0.num < 0L, "negative"),
        @cqc.classify(p.a.0.num > 0L && p.b.0.num > 0L, "both positive"),
      ]
    },
    count=100,
  )
}

///|
#derive(Debug)
priv struct NonZeroSmallInt64(Int64)

///|
impl @cqc.Arbitrary for NonZeroSmallInt64 with fn arbitrary(size, rs) {
  NonZeroSmallInt64(
    @cqc.int_range(-31, 31, inclusive=true)
    .map(raw => if raw == 0 { 2L } else { raw.to_int64() })
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for NonZeroSmallInt64 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v != 0L)
  .map(v => NonZeroSmallInt64(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct MinValGcdCase {
  other : NonZeroSmallInt64
  min_in_num : Bool
}

///|
test "Rational gcd handles Int64::min_value safely" {
  let min_val = -9223372036854775808L
  let min_big = @bigint.BigInt::from_int64(min_val)
  @cqc.check(
    (c : MinValGcdCase) => {
      let other = c.other.0
      if c.min_in_num {
        let den = if other < 0L && other % 2L != 0L {
          other * 2L
        } else {
          other
        }
        let actual = @time.Rational(min_val, den)
        assert_eq(
          Some(actual),
          big_to_rational(min_big, @bigint.BigInt::from_int64(den)),
        )
      } else {
        let num = if other % 2L == 0L { other } else { other * 2L }
        let actual = @time.Rational(num, min_val)
        assert_eq(
          Some(actual),
          big_to_rational(@bigint.BigInt::from_int64(num), min_big),
        )
      }
      assert_eq(@time.Rational(0L, min_val), @time.Rational(0L, 1L))
      assert_eq(@time.Rational(min_val, min_val), @time.Rational(1L, 1L))
      true
    },
    observe=c => {
      [
        @cqc.classify(c.min_in_num, "min in numerator"),
        @cqc.classify(!c.min_in_num, "min in denominator"),
      ]
    },
    count=100,
  )
}

///|
test "panic Rational(1, Int64::min_value) overflow" {
  ignore(@time.Rational(1L, -9223372036854775808L))
}

///|
test "panic Rational(-1, Int64::min_value) overflow" {
  ignore(@time.Rational(-1L, -9223372036854775808L))
}

///|
test "panic Rational(Int64::min_value, -1) overflow" {
  ignore(@time.Rational(-9223372036854775808L, -1L))
}

///|
test "panic Rational division by Int64::min_value overflow" {
  ignore(@time.Rational(1L, 1L) / @time.Rational(-9223372036854775808L, 1L))
}

///|
test "panic Rational division Int64::min_value by -1 overflow" {
  ignore(@time.Rational(-9223372036854775808L, 1L) / @time.Rational(-1L, 1L))
}

///|
test "panic Rational add overflow" {
  ignore(@time.Rational(9223372036854775807L, 1L) + r(1, 1))
}

///|
test "panic Rational sub overflow" {
  ignore(@time.Rational(-9223372036854775808L, 1L) - r(1, 1))
}

///|
test "panic Rational mul overflow" {
  ignore(@time.Rational(9223372036854775807L, 1L) * r(2, 1))
}

///|
fn big_gcd_signed(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  let zero = @bigint.BigInt::from_int(0)
  let mut x = if a < zero { -a } else { a }
  let mut y = if b < zero { -b } else { b }
  while y != zero {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn big_to_rational(
  num : @bigint.BigInt,
  den : @bigint.BigInt,
) -> @time.Rational? {
  let zero = @bigint.BigInt::from_int(0)
  guard den != zero else { return None }
  let (n, d) = if den < zero { (-num, -den) } else { (num, den) }
  if n == zero {
    return Some(@time.Rational::from_int(0))
  }
  let g = big_gcd_signed(n, d)
  let rn = n / g
  let rd = d / g
  let min_i64 = @bigint.BigInt::from_int64(-9223372036854775808L)
  let max_i64 = @bigint.BigInt::from_int64(9223372036854775807L)
  guard rn >= min_i64 && rn <= max_i64 && rd <= max_i64 else { return None }
  Some(@time.Rational(rn.to_int64(), rd.to_int64()))
}

///|
let prop_num_pool : Array[Int64] = [
  0L, 1L, -1L, 2L, -2L, 3L, -3L, 5L, -7L, 12L, -15L, 2147483647L, -2147483648L, 4294967291L,
  -4294967291L, 1152921504606846976L, -1152921504606846976L, 2305843009213693952L,
  -2305843009213693952L, 4611686018427387904L, -4611686018427387904L, 9223372036854775806L,
  -9223372036854775807L, 9223372036854775807L, -9223372036854775808L,
]

///|
let prop_den_pool : Array[Int64] = [
  1L, 2L, 3L, 4L, 5L, 6L, 7L, 10L, 12L, 15L, 90L, 48000L, 2147483647L, 4294967279L,
  4294967291L, 4611686018427387903L, 9223372036854775783L, 9223372036854775807L,
]

///|
fn pick_rational(seed_n : Int32, seed_d : Int32) -> @time.Rational {
  let n = prop_num_pool[(seed_n & 0x7fffffff) % prop_num_pool.length()]
  let d = prop_den_pool[(seed_d & 0x7fffffff) % prop_den_pool.length()]
  @time.Rational(n, d)
}

///|
test "prop: checked Rational arithmetic matches exact BigInt model" {
  @qc.quick_check_fn(
    fn(inputs : (Int32, Int32, Int32, Int32)) {
      let (an, ad, bn, bd) = inputs
      let a = pick_rational(an, ad)
      let b = pick_rational(bn, bd)
      let ba_n = @bigint.BigInt::from_int64(a.num)
      let ba_d = @bigint.BigInt::from_int64(a.den)
      let bb_n = @bigint.BigInt::from_int64(b.num)
      let bb_d = @bigint.BigInt::from_int64(b.den)

      let expected_add = big_to_rational(ba_n * bb_d + bb_n * ba_d, ba_d * bb_d)
      let expected_sub = big_to_rational(ba_n * bb_d - bb_n * ba_d, ba_d * bb_d)
      let expected_mul = big_to_rational(ba_n * bb_n, ba_d * bb_d)
      let expected_div = big_to_rational(ba_n * bb_d, ba_d * bb_n)
      let expected_neg = big_to_rational(-ba_n, ba_d)

      a.checked_add(b) == expected_add &&
      a.checked_sub(b) == expected_sub &&
      a.checked_mul(b) == expected_mul &&
      a.checked_div(b) == expected_div &&
      a.checked_neg() == expected_neg
    },
    max_success=2000,
  )
}

///|
test "Rational::compare_fraction matches Rational::compare across signs and unreduced fractions" {
  let cases : Array[(@time.Rational, Int64, Int64)] = [
    (@time.Rational(0L, 1L), 0L, 1L),
    (@time.Rational(0L, 1L), 0L, 48000L),
    (@time.Rational(1L, 2L), 2L, 4L),
    (@time.Rational(1L, 2L), 3L, 6L),
    (@time.Rational(1L, 2L), 5L, 11L),
    (@time.Rational(1L, 2L), 6L, 11L),
    (@time.Rational(-3L, 4L), -6L, 8L),
    (@time.Rational(-3L, 4L), -5L, 8L),
    (@time.Rational(-3L, 4L), -7L, 8L),
    (@time.Rational(123456789L, 48000L), 123456789L, 48000L),
    (@time.Rational(123456789L, 48000L), 123456790L, 48000L),
    (@time.Rational(123456789L, 48000L), 123456788L, 48000L),
  ]
  for (r, num, den) in cases {
    assert_eq(r.compare_fraction(num, den), r.compare(@time.Rational(num, den)))
  }
}

///|
test "Rational::compare_fraction handles Int64 extremes without overflow" {
  let min_i64 = -9223372036854775808L
  let max_i64 = 9223372036854775807L
  assert_eq(@time.Rational(min_i64, 1L).compare_fraction(min_i64, 1L), 0)
  assert_eq(@time.Rational(min_i64, 1L).compare_fraction(min_i64, 2L), -1)
  assert_eq(@time.Rational(min_i64, 2L).compare_fraction(min_i64, 1L), 1)
  assert_eq(@time.Rational(min_i64, 3L).compare_fraction(min_i64, 5L), -1)
  assert_eq(@time.Rational(min_i64, max_i64).compare_fraction(-1L, 1L), -1)
  assert_eq(
    @time.Rational(min_i64, max_i64).compare_fraction(
      min_i64 + 1L,
      max_i64 - 1L,
    ),
    1,
  )
  assert_eq(@time.Rational(max_i64, 1L).compare_fraction(max_i64, 1L), 0)
  assert_eq(@time.Rational(max_i64, max_i64 - 1L).compare_fraction(1L, 1L), 1)
}

///|
test "panic Rational::compare_fraction rejects zero denominator" {
  ignore(@time.Rational(1L, 2L).compare_fraction(1L, 0L))
}

///|
test "panic Rational::compare_fraction rejects negative denominator" {
  ignore(@time.Rational(1L, 2L).compare_fraction(1L, -2L))
}
