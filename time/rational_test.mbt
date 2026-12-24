///|
fn r(num : Int32, den : Int32) -> @time.Rational {
  @time.Rational(num.to_int64(), den.to_int64())
}

///|
test "simplification and human-readable Show formatting" {
  inspect(r(6, 4), content="3/2")
  inspect(r(2, 4), content="1/2")
  inspect(@time.Rational(3L, -4L), content="-3/4")
  inspect(@time.Rational(-3L, -4L), content="3/4")
  inspect(@time.Rational::zero(), content="0")
  inspect(@time.Rational::one(), content="1")
  inspect(@time.Rational::from_int(5), content="5")
  inspect(@time.Rational::from_int64(-12L), content="-12")
}

///|
test "operators: +, -, *, /, unary -" {
  inspect(r(1, 2) + r(1, 3), content="5/6")
  inspect(r(3, 4) - r(1, 4), content="1/2")
  inspect(r(2, 3) * r(3, 4), content="1/2")
  inspect(r(3, 4) / r(3, 2), content="1/2")
  inspect(-r(3, 4), content="-3/4")
  inspect(-r(-3, 4), content="3/4")
  inspect(-@time.Rational::zero(), content="0")
}

///|
test "predicates, accessors, abs, reciprocal, floor, ceil" {
  let neg = r(-7, 4)
  assert_eq(neg.numerator(), -7L)
  assert_eq(neg.denominator(), 4L)
  assert_true(neg.is_negative())
  assert_false(neg.is_positive())
  assert_false(neg.is_zero())
  assert_false(neg.is_integer())
  inspect(neg.abs(), content="7/4")
  inspect(neg.reciprocal(), content="-4/7")
  assert_eq(neg.floor(), -2L)
  assert_eq(neg.ceil(), -1L)

  let pos = r(7, 4)
  assert_true(pos.is_positive())
  assert_eq(pos.floor(), 1L)
  assert_eq(pos.ceil(), 2L)

  let exact_neg = r(-4, 4)
  assert_true(exact_neg.is_integer())
  assert_eq(exact_neg.floor(), -1L)
  assert_eq(exact_neg.ceil(), -1L)

  let zero = @time.Rational::zero()
  assert_true(zero.is_zero())
  assert_true(zero.is_integer())
  assert_eq(zero.floor(), 0L)
  assert_eq(zero.ceil(), 0L)
  inspect(r(1, 4).to_double(), content="0.25")
}

///|
fn assert_rational_error(
  f : () -> @time.Rational raise @time.RationalError,
  expected : @time.RationalError,
) -> Unit raise {
  let mut actual : @time.RationalError? = None
  let _ = f() catch {
    e => {
      actual = Some(e)
      @time.Rational::zero()
    }
  }
  assert_eq(actual, Some(expected))
}

///|
fn capture_rational_option(
  f : () -> @time.Rational raise @time.RationalError,
) -> @time.Rational? {
  Some(f()) catch {
    _ => None
  }
}

///|
test "checked construction and arithmetic distinguish DivisionByZero and Overflow" {
  assert_rational_error(
    () => @time.Rational::checked(1L, 0L),
    @time.DivisionByZero,
  )
  assert_rational_error(
    () => @time.Rational::checked(1L, -9223372036854775808L),
    @time.Overflow,
  )
  assert_rational_error(
    () => @time.Rational::one().div_checked(@time.Rational::zero()),
    @time.DivisionByZero,
  )
  assert_rational_error(
    () => @time.Rational::zero().reciprocal_checked(),
    @time.DivisionByZero,
  )
  assert_rational_error(
    () => @time.Rational::from_int64(-9223372036854775808L).neg_checked(),
    @time.Overflow,
  )
  assert_rational_error(
    () => @time.Rational::from_int64(-9223372036854775808L).reciprocal_checked(),
    @time.Overflow,
  )
  assert_rational_error(
    () => {
      @time.Rational::from_int64(9223372036854775807L).add_checked(
        @time.Rational::one(),
      )
    },
    @time.Overflow,
  )
}

///|
test "compare: 1/2 < 2/3 and 2/4 == 1/2" {
  let a = r(1, 2)
  let b = r(2, 3)
  assert_true(a < b)
  assert_true(b > a)
  assert_true(r(2, 4) == a)
  assert_eq(Compare::compare(r(2, 4), a), 0)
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
  assert_true(a / @time.Rational(1L, d) == @time.Rational::from_int64(n))
}

///|
test "comparison and floor do not overflow intermediate products" {
  let min_i64 = -9223372036854775808L
  let max_i64 = 9223372036854775807L
  let a = @time.Rational(max_i64, 3L)
  let b = @time.Rational(max_i64, 4L)
  assert_true(a > b)
  assert_true(@time.Rational(-max_i64, 3L) < @time.Rational(-max_i64, 4L))
  assert_eq(@time.Rational(-max_i64, 3L).floor(), -3074457345618258603L)
  assert_eq(
    Compare::compare(
      @time.Rational::from_int64(min_i64),
      @time.Rational(min_i64, 2L),
    ),
    -1,
  )
  assert_eq(
    Compare::compare(@time.Rational(min_i64, 3L), @time.Rational(min_i64, 5L)),
    -1,
  )
  assert_eq(
    Compare::compare(
      @time.Rational(min_i64, max_i64),
      @time.Rational::from_int64(-1L),
    ),
    -1,
  )
  assert_eq(
    Compare::compare(
      @time.Rational(min_i64, max_i64),
      @time.Rational(min_i64 + 1L, max_i64 - 1L),
    ),
    1,
  )
  assert_eq(
    Compare::compare(
      @time.Rational(max_i64, max_i64 - 1L),
      @time.Rational::one(),
    ),
    1,
  )
}

///|
test "rational identities preserve large negative normalized values" {
  let value = @time.Rational(-9223372036854775807L, 7L)
  let zero = @time.Rational::zero()
  let one = @time.Rational::one()
  assert_true(value + zero == value)
  assert_true(value - zero == value)
  assert_true(value * one == value)
  assert_true(value / one == value)
  assert_true(zero + value == value)
}

///|
test "panic division by zero rational" {
  ignore(@time.Rational::from_int(3) / @time.Rational::zero())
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
  @cqc.Shrink::shrink((self.0.numerator(), self.0.denominator()))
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
      let rem = a % b
      a = b
      b = rem
    }
    a
  }

  @cqc.check(
    (p : SmallRationalPair) => {
      let a = p.a.0
      let b = p.b.0
      if !a.is_positive() || !b.is_positive() {
        assert_rational_error(() => a.lcm(b), @time.NonPositive)
      } else {
        let l = a.lcm(b)
        assert_true(l.is_positive())
        let qa = l / a
        let qb = l / b
        assert_true(qa.is_integer())
        assert_true(qb.is_integer())
        assert_eq(gcd_i64(qa.numerator(), qb.numerator()), 1L)
      }
      true
    },
    observe=p => {
      [
        @cqc.classify(p.a.0.is_zero() || p.b.0.is_zero(), "zero"),
        @cqc.classify(p.a.0.is_negative() || p.b.0.is_negative(), "negative"),
        @cqc.classify(
          p.a.0.is_positive() && p.b.0.is_positive(),
          "both positive",
        ),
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
      assert_eq(@time.Rational(0L, min_val), @time.Rational::zero())
      assert_eq(@time.Rational(min_val, min_val), @time.Rational::one())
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
  ignore(
    @time.Rational::one() / @time.Rational::from_int64(-9223372036854775808L),
  )
}

///|
test "panic Rational division Int64::min_value by -1 overflow" {
  ignore(
    @time.Rational::from_int64(-9223372036854775808L) /
    @time.Rational::from_int64(-1L),
  )
}

///|
test "panic Rational add overflow" {
  ignore(
    @time.Rational::from_int64(9223372036854775807L) + @time.Rational::one(),
  )
}

///|
test "panic Rational sub overflow" {
  ignore(
    @time.Rational::from_int64(-9223372036854775808L) - @time.Rational::one(),
  )
}

///|
test "panic Rational mul overflow" {
  ignore(@time.Rational::from_int64(9223372036854775807L) * r(2, 1))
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
    return Some(@time.Rational::zero())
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
test "prop: checked Rational arithmetic and comparison match exact BigInt model" {
  @qc.quick_check_fn(
    fn(inputs : (Int32, Int32, Int32, Int32)) {
      let (an, ad, bn, bd) = inputs
      let a = pick_rational(an, ad)
      let b = pick_rational(bn, bd)
      let ba_n = @bigint.BigInt::from_int64(a.numerator())
      let ba_d = @bigint.BigInt::from_int64(a.denominator())
      let bb_n = @bigint.BigInt::from_int64(b.numerator())
      let bb_d = @bigint.BigInt::from_int64(b.denominator())

      let expected_add = big_to_rational(ba_n * bb_d + bb_n * ba_d, ba_d * bb_d)
      let expected_sub = big_to_rational(ba_n * bb_d - bb_n * ba_d, ba_d * bb_d)
      let expected_mul = big_to_rational(ba_n * bb_n, ba_d * bb_d)
      let expected_div = big_to_rational(ba_n * bb_d, ba_d * bb_n)
      let expected_neg = big_to_rational(-ba_n, ba_d)
      let expected_recip = big_to_rational(ba_d, ba_n)
      let expected_cmp = (ba_n * bb_d).compare(bb_n * ba_d)

      capture_rational_option(() => a.add_checked(b)) == expected_add &&
      capture_rational_option(() => a.sub_checked(b)) == expected_sub &&
      capture_rational_option(() => a.mul_checked(b)) == expected_mul &&
      capture_rational_option(() => a.div_checked(b)) == expected_div &&
      capture_rational_option(() => a.neg_checked()) == expected_neg &&
      capture_rational_option(() => a.reciprocal_checked()) == expected_recip &&
      Compare::compare(a, b) == expected_cmp
    },
    max_success=2000,
  )
}
