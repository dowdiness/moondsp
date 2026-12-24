///|
/// Errors raised by exact `Rational` construction and checked arithmetic.
/// Unit variants compile without heap allocation on native C.
#derive(Eq, Debug)
pub(all) suberror RationalError {
  Overflow
  DivisionByZero
  NonPositive
}

///|
pub impl Show for RationalError with fn output(self, logger) {
  match self {
    Overflow => logger.write_string("rational overflow")
    DivisionByZero => logger.write_string("division by zero")
    NonPositive => logger.write_string("non-positive rational")
  }
}

///|
/// Exact fraction for musical time backed by `Int64` numerator and denominator.
///
/// Invariants:
/// - `denominator > 0` (sign lives in `numerator`)
/// - `numerator` and `denominator` are coprime (`0` is always `0/1`)
///
/// All checked operations (`*_checked`) cancel common factors before
/// multiplying and raise `RationalError` instead of wrapping. Operator traits
/// (`Add`, `Sub`, `Mul`, `Div`, `Neg`) trap on overflow or division by zero
/// and remain zero-allocation on native C.
#valtype
#derive(Eq, Hash)
pub struct Rational {
  numerator : Int64
  denominator : Int64
}

///|
pub impl Show for Rational with fn output(self, logger) {
  if self.numerator == 0L {
    logger.write_char('0')
  } else if self.denominator == 1L {
    Show::output(self.numerator, logger)
  } else {
    Show::output(self.numerator, logger)
    logger.write_char('/')
    Show::output(self.denominator, logger)
  }
}

///|
pub impl @debug.Debug for Rational with fn to_repr(self) {
  @debug.Repr::literal(Show::to_string(self))
}

///|

///|
/// Unsigned magnitude of an `Int64`, representing `Int64::MIN_VALUE` as `2^63`
/// without signed overflow.
fn Int64::unsigned_abs(self : Int64) -> UInt64 {
  let bits = self.reinterpret_as_uint64()
  if self < 0L {
    0UL - bits
  } else {
    bits
  }
}

///|
pub impl Compare for Rational with fn compare(self : Rational, other : Rational) -> Int32 {
  if self.denominator == other.denominator {
    return self.numerator.compare(other.numerator)
  }
  let left_sign = self.numerator.compare(0L)
  let right_sign = other.numerator.compare(0L)
  if left_sign != right_sign {
    return left_sign.compare(right_sign)
  }
  let left_product = U128::from_product(
    self.numerator.unsigned_abs(),
    other.denominator.reinterpret_as_uint64(),
  )
  let right_product = U128::from_product(
    other.numerator.unsigned_abs(),
    self.denominator.reinterpret_as_uint64(),
  )
  let magnitude_order = left_product.compare(right_product)
  if left_sign < 0 {
    -magnitude_order
  } else {
    magnitude_order
  }
}

///|
const INT64_MAX_U64 : UInt64 = 9223372036854775807UL

///|
const INT64_MIN_ABS_U64 : UInt64 = 9223372036854775808UL

///|
const INT64_MIN_I64 : Int64 = -9223372036854775808L

///|
let rational_zero : Rational = { numerator: 0L, denominator: 1L, }

///|
let rational_one : Rational = { numerator: 1L, denominator: 1L, }

///|
/// Private overflow sentinel (`den == 0` is impossible for any valid
/// `Rational`, which always satisfies `den > 0`). Returning `Rational` instead
/// of `Rational?` or `Rational raise RationalError` from internal helpers keeps
/// native C zero-allocation (`#valtype`) AND avoids WasmGC `Result` boxing on
/// non-raising hot paths. Never escapes any `pub` function.
let rational_overflow : Rational = { numerator: 0L, denominator: 0L, }

///|
priv enum SignOp {
  Add
  Subtract
}

///|

///|
/// Binary GCD (Stein's algorithm): computes `gcd(a, b)` using trailing-zero
/// shifts and subtraction with zero division instructions.
fn gcd_u64(a : UInt64, b : UInt64) -> UInt64 {
  guard a != 0UL else { return b }
  guard b != 0UL else { return a }
  let shift = (a | b).ctz()
  let mut u = a >> a.ctz()
  let mut v = b >> b.ctz()
  while u != v {
    if u > v {
      u = u - v
      u = u >> u.ctz()
    } else {
      v = v - u
      v = v >> v.ctz()
    }
  }
  u << shift
}

///|
fn pack_reduced(abs_num : UInt64, den : UInt64, is_negative : Bool) -> Rational {
  guard den != 0UL && den <= INT64_MAX_U64 else { return rational_overflow }
  guard abs_num != 0UL else { return rational_zero }
  let signed_den = den.reinterpret_as_int64()
  if is_negative {
    guard abs_num <= INT64_MIN_ABS_U64 else { return rational_overflow }
    {
      numerator: (0UL - abs_num).reinterpret_as_int64(),
      denominator: signed_den,
    }
  } else {
    guard abs_num <= INT64_MAX_U64 else { return rational_overflow }
    { numerator: abs_num.reinterpret_as_int64(), denominator: signed_den, }
  }
}

///|
fn reduce_nonzero_denominator(
  numerator : Int64,
  denominator : Int64,
) -> Rational {
  guard numerator != 0L else { return rational_zero }
  guard denominator != 1L else { return { numerator, denominator: 1L, } }
  let abs_num = numerator.unsigned_abs()
  let abs_den = denominator.unsigned_abs()
  let common = gcd_u64(abs_num, abs_den)
  let is_negative = (numerator < 0L) != (denominator < 0L)
  if common == 1UL {
    pack_reduced(abs_num, abs_den, is_negative)
  } else {
    pack_reduced(abs_num / common, abs_den / common, is_negative)
  }
}

///|
pub fn Rational::zero() -> Rational {
  rational_zero
}

///|
pub fn Rational::one() -> Rational {
  rational_one
}

///|
pub impl Default for Rational with fn default() -> Rational {
  rational_zero
}

///|
/// Construct a whole-number `Rational` (`value / 1`) without GCD reduction.
pub fn Rational::from_int64(value : Int64) -> Rational {
  { numerator: value, denominator: 1L, }
}

///|
pub fn Rational::from_int(value : Int32) -> Rational {
  Rational::from_int64(value.to_int64())
}

///|
/// Construct a reduced `Rational`, raising `DivisionByZero` when
/// `denominator == 0` or `Overflow` when the reduced form does not fit in
/// `Int64`.
pub fn Rational::checked(
  numerator : Int64,
  denominator : Int64,
) -> Rational raise RationalError {
  guard denominator != 0L else { raise DivisionByZero }
  let result = reduce_nonzero_denominator(numerator, denominator)
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
/// Construct a reduced `Rational`. Traps via `panic()` on invalid input so
/// native render hot paths stay free of string/formatting allocations and
/// WasmGC avoids boxing a `Result` wrapper.
pub fn Rational::Rational(numerator : Int64, denominator : Int64) -> Rational {
  guard denominator != 0L else { panic() }
  let result = reduce_nonzero_denominator(numerator, denominator)
  guard result.denominator != 0L else { panic() }
  result
}

///|
pub fn Rational::is_zero(self : Rational) -> Bool {
  self.numerator == 0L
}

///|
pub fn Rational::is_positive(self : Rational) -> Bool {
  self.numerator > 0L
}

///|
pub fn Rational::is_negative(self : Rational) -> Bool {
  self.numerator < 0L
}

///|
pub fn Rational::is_integer(self : Rational) -> Bool {
  self.denominator == 1L
}

///|
pub fn Rational::to_double(self : Rational) -> Double {
  self.numerator.to_double() / self.denominator.to_double()
}

///|
pub fn Rational::floor(self : Rational) -> Int64 {
  guard self.denominator != 1L else { return self.numerator }
  let quotient = self.numerator / self.denominator
  if self.numerator % self.denominator < 0L {
    quotient - 1L
  } else {
    quotient
  }
}

///|
pub fn Rational::ceil(self : Rational) -> Int64 {
  guard self.denominator != 1L else { return self.numerator }
  let quotient = self.numerator / self.denominator
  if self.numerator % self.denominator > 0L {
    quotient + 1L
  } else {
    quotient
  }
}

///|
/// Fractional cycle phase in `[0, 1)`, satisfying
/// `self == Rational::from_int64(self.floor()) + self.fract()`.
pub fn Rational::fract(self : Rational) -> Rational {
  guard self.denominator != 1L else { return rational_zero }
  let remainder = self.numerator % self.denominator
  let phase = if remainder < 0L {
    remainder + self.denominator
  } else {
    remainder
  }
  { numerator: phase, denominator: self.denominator, }
}

///|
pub fn Rational::abs(self : Rational) -> Rational {
  if self.numerator < 0L {
    -self
  } else {
    self
  }
}

///|
pub fn Rational::neg_checked(self : Rational) -> Rational raise RationalError {
  guard self.numerator != INT64_MIN_I64 else { raise Overflow }
  { numerator: -self.numerator, denominator: self.denominator, }
}

///|
pub fn Rational::reciprocal_checked(
  self : Rational,
) -> Rational raise RationalError {
  guard self.numerator != 0L else { raise DivisionByZero }
  let result = pack_reduced(
    self.denominator.reinterpret_as_uint64(),
    self.numerator.unsigned_abs(),
    self.numerator < 0L,
  )
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
pub fn Rational::reciprocal(self : Rational) -> Rational {
  guard self.numerator != 0L else { panic() }
  let result = pack_reduced(
    self.denominator.reinterpret_as_uint64(),
    self.numerator.unsigned_abs(),
    self.numerator < 0L,
  )
  guard result.denominator != 0L else { panic() }
  result
}

///|
/// Reduces `wide_num / (reduced_left_den * right_den)` using the only possible
/// remaining common factor (`common_den = gcd(left_den, right_den)`).
fn reduce_wide_fraction(
  wide_num : U128,
  common_den~ : UInt64,
  reduced_left_den~ : UInt64,
  right_den~ : UInt64,
  is_negative~ : Bool,
) -> Rational {
  let (reduced_num, reduced_right_den) = if common_den == 1UL {
    guard wide_num.hi == 0UL else { return rational_overflow }
    (wide_num.lo, right_den)
  } else if wide_num.hi == 0UL {
    let cancel = gcd_u64(wide_num.lo, common_den)
    if cancel == 1UL {
      (wide_num.lo, right_den)
    } else {
      (wide_num.lo / cancel, right_den / cancel)
    }
  } else {
    let by_common = wide_num.divmod(common_den)
    let cancel = gcd_u64(by_common.remainder, common_den)
    let reduced = wide_num.divmod(cancel)
    guard reduced.quotient_hi == 0UL else { return rational_overflow }
    (reduced.quotient_lo, right_den / cancel)
  }
  guard (reduced_left_den | reduced_right_den) <= 0x7FFF_FFFFUL ||
    reduced_left_den <= INT64_MAX_U64 / reduced_right_den else {
    return rational_overflow
  }
  pack_reduced(reduced_num, reduced_left_den * reduced_right_den, is_negative)
}

///|
fn combine_fractions(
  left : Rational,
  right : Rational,
  op : SignOp,
) -> Rational {
  guard right.numerator != 0L else { return left }
  if left.numerator == 0L {
    return match op {
      Add => right
      Subtract =>
        if right.numerator == INT64_MIN_I64 {
          rational_overflow
        } else {
          { numerator: -right.numerator, denominator: right.denominator, }
        }
    }
  }
  let left_negative = left.numerator < 0L
  let right_negative = match op {
    Add => right.numerator < 0L
    Subtract => right.numerator > 0L
  }
  let left_num = left.numerator.unsigned_abs()
  let right_num = right.numerator.unsigned_abs()
  let left_den = left.denominator.reinterpret_as_uint64()
  let right_den = right.denominator.reinterpret_as_uint64()
  let (common_den, reduced_left_den, left_term, right_term) = if left_den ==
    right_den {
    (
      left_den,
      1UL,
      U128::{ hi: 0UL, lo: left_num, },
      U128::{ hi: 0UL, lo: right_num, },
    )
  } else {
    let common_den = gcd_u64(left_den, right_den)
    let (reduced_left_den, reduced_right_den) = if common_den == 1UL {
      (left_den, right_den)
    } else {
      (left_den / common_den, right_den / common_den)
    }
    // |left_num| * reduced_right_den + |right_num| * reduced_left_den < 2^127,
    // so the scaled numerator always fits in unsigned 128-bit arithmetic.
    (
      common_den,
      reduced_left_den,
      U128::from_product(left_num, reduced_right_den),
      U128::from_product(right_num, reduced_left_den),
    )
  }
  let mut combined_num : U128 = { hi: 0UL, lo: 0UL, }
  let mut result_negative = false
  if left_negative == right_negative {
    combined_num = left_term.add(right_term)
    result_negative = left_negative
  } else {
    let order = left_term.compare(right_term)
    if order == 0 {
      return rational_zero
    } else if order > 0 {
      combined_num = left_term.sub(right_term)
      result_negative = left_negative
    } else {
      combined_num = right_term.sub(left_term)
      result_negative = right_negative
    }
  }
  reduce_wide_fraction(
    combined_num,
    common_den~,
    reduced_left_den~,
    right_den~,
    is_negative=result_negative,
  )
}

///|
/// Exact product `(left_num / left_den) * (right_num / right_den)` with
/// cross-cancellation before multiplication. Assumes each fraction is already
/// reduced and non-zero.
fn cross_cancel_product(
  left_num : UInt64,
  left_den : UInt64,
  right_num : UInt64,
  right_den : UInt64,
  is_negative : Bool,
) -> Rational {
  let cancel_lr = gcd_u64(left_num, right_den)
  let cancel_rl = gcd_u64(right_num, left_den)
  let (reduced_left_num, reduced_right_den) = if cancel_lr == 1UL {
    (left_num, right_den)
  } else {
    (left_num / cancel_lr, right_den / cancel_lr)
  }
  let (reduced_right_num, reduced_left_den) = if cancel_rl == 1UL {
    (right_num, left_den)
  } else {
    (right_num / cancel_rl, left_den / cancel_rl)
  }
  let num_limit = if is_negative { INT64_MIN_ABS_U64 } else { INT64_MAX_U64 }
  guard (
      (reduced_left_num | reduced_right_num) <= 0x7FFF_FFFFUL ||
      reduced_left_num <= num_limit / reduced_right_num
    ) &&
    (
      (reduced_left_den | reduced_right_den) <= 0x7FFF_FFFFUL ||
      reduced_left_den <= INT64_MAX_U64 / reduced_right_den
    ) else {
    return rational_overflow
  }
  pack_reduced(
    reduced_left_num * reduced_right_num,
    reduced_left_den * reduced_right_den,
    is_negative,
  )
}

///|
fn mul_raw(left : Rational, right : Rational) -> Rational {
  guard left.numerator != 0L && right.numerator != 0L else {
    return rational_zero
  }
  guard !(right.numerator == 1L && right.denominator == 1L) else { return left }
  guard !(left.numerator == 1L && left.denominator == 1L) else { return right }
  cross_cancel_product(
    left.numerator.unsigned_abs(),
    left.denominator.reinterpret_as_uint64(),
    right.numerator.unsigned_abs(),
    right.denominator.reinterpret_as_uint64(),
    (left.numerator < 0L) != (right.numerator < 0L),
  )
}

///|
fn div_nonzero_raw(left : Rational, right : Rational) -> Rational {
  guard left.numerator != 0L else { return rational_zero }
  guard !(right.numerator == 1L && right.denominator == 1L) else { return left }
  cross_cancel_product(
    left.numerator.unsigned_abs(),
    left.denominator.reinterpret_as_uint64(),
    right.denominator.reinterpret_as_uint64(),
    right.numerator.unsigned_abs(),
    (left.numerator < 0L) != (right.numerator < 0L),
  )
}

///|
pub fn Rational::add_checked(
  self : Rational,
  other : Rational,
) -> Rational raise RationalError {
  let result = combine_fractions(self, other, Add)
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
pub fn Rational::sub_checked(
  self : Rational,
  other : Rational,
) -> Rational raise RationalError {
  let result = combine_fractions(self, other, Subtract)
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
pub fn Rational::mul_checked(
  self : Rational,
  other : Rational,
) -> Rational raise RationalError {
  let result = mul_raw(self, other)
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
pub fn Rational::div_checked(
  self : Rational,
  other : Rational,
) -> Rational raise RationalError {
  guard other.numerator != 0L else { raise DivisionByZero }
  let result = div_nonzero_raw(self, other)
  guard result.denominator != 0L else { raise Overflow }
  result
}

///|
pub impl Add for Rational with fn add(self : Rational, other : Rational) -> Rational {
  let result = combine_fractions(self, other, Add)
  guard result.denominator != 0L else { panic() }
  result
}

///|
pub impl Sub for Rational with fn sub(self : Rational, other : Rational) -> Rational {
  let result = combine_fractions(self, other, Subtract)
  guard result.denominator != 0L else { panic() }
  result
}

///|
pub impl Mul for Rational with fn mul(self : Rational, other : Rational) -> Rational {
  let result = mul_raw(self, other)
  guard result.denominator != 0L else { panic() }
  result
}

///|
pub impl Div for Rational with fn div(self : Rational, other : Rational) -> Rational {
  guard other.numerator != 0L else { panic() }
  let result = div_nonzero_raw(self, other)
  guard result.denominator != 0L else { panic() }
  result
}

///|
pub impl Neg for Rational with fn neg(self : Rational) -> Rational {
  guard self.numerator != INT64_MIN_I64 else { panic() }
  { numerator: -self.numerator, denominator: self.denominator, }
}

///|
/// The least common multiple of two positive fractions: the shortest span that
/// whole multiples of both fill.
pub fn Rational::lcm(
  self : Rational,
  other : Rational,
) -> Rational raise RationalError {
  guard self.numerator > 0L && other.numerator > 0L else { raise NonPositive }
  // For reduced fractions, lcm(p/q, r/s) = lcm(p, r) / gcd(q, s).
  let left_num = self.numerator.reinterpret_as_uint64()
  let right_num = other.numerator.reinterpret_as_uint64()
  let common_num = gcd_u64(left_num, right_num)
  let scaled_left = if common_num == 1UL {
    left_num
  } else {
    left_num / common_num
  }
  guard (scaled_left | right_num) <= 0x7FFF_FFFFUL ||
    scaled_left <= INT64_MAX_U64 / right_num else {
    raise Overflow
  }
  let common_den = gcd_u64(
    self.denominator.reinterpret_as_uint64(),
    other.denominator.reinterpret_as_uint64(),
  )
  {
    numerator: (scaled_left * right_num).reinterpret_as_int64(),
    denominator: common_den.reinterpret_as_int64(),
  }
}
