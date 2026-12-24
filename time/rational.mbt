///|
/// Exact fraction for musical time. Int64 numerator and denominator.
///
/// WHY Int64: MoonBit Int is 32-bit. Cross-multiplication for comparison
/// and nested fast/slow transforms overflow 32-bit quickly in live sessions.
///
/// Invariants (enforced by Rational):
/// - den is always positive (sign lives in num)
/// - num/den is always in lowest terms (GCD-reduced)
/// Checked arithmetic (`checked_add`, `checked_sub`, `checked_mul`,
/// `checked_div`, `checked_neg`) cancels common factors before multiplying and
/// returns `None` instead of wrapping when the exact reduced result does not
/// fit in Int64. Operator traits (`Add`, `Sub`, `Mul`, `Div`) trap on
/// overflow rather than wrapping and stay zero-allocation on native C via
/// `#valtype` intermediate structs (`U128`, `DivMod128`, `CheckedRational`);
/// comparisons avoid cross-products entirely.
#valtype
#derive(Eq, Hash, Debug)
pub struct Rational {
  num : Int64
  den : Int64
}

///|
pub impl Show for Rational with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
const INT64_MAX_U64 : UInt64 = 9223372036854775807UL

///|
const INT64_MIN_ABS_U64 : UInt64 = 9223372036854775808UL

///|
const INT64_MIN_I64 : Int64 = -9223372036854775808L

///|
const FAST_PART_LIMIT : UInt64 = 0x7FFFFFFFUL

///|
let rational_zero : Rational = { num: 0L, den: 1L, }

///|
let rational_one : Rational = { num: 1L, den: 1L, }

///|
/// Unboxed unsigned 128-bit integer for zero-allocation wide arithmetic.
#valtype
priv struct U128 {
  hi : UInt64
  lo : UInt64
}

///|
/// Unboxed 128-by-64 division result (quotient + remainder).
#valtype
priv struct DivMod128 {
  q_hi : UInt64
  q_lo : UInt64
  rem : UInt64
}

///|
/// Unboxed checked-arithmetic result used by `Add`/`Sub`/`Mul`/`Div` so
/// native C hot paths never box `Option[Rational]`.
#valtype
priv struct CheckedRational {
  ok : Bool
  val : Rational
}

///|
fn checked_ok(val : Rational) -> CheckedRational {
  { ok: true, val, }
}

///|
fn checked_none() -> CheckedRational {
  { ok: false, val: rational_zero, }
}

///|
fn CheckedRational::to_option(self : CheckedRational) -> Rational? {
  if self.ok {
    Some(self.val)
  } else {
    None
  }
}

///|
fn abs_u64(v : Int64) -> UInt64 {
  if v < 0L {
    0UL - v.reinterpret_as_uint64()
  } else {
    v.reinterpret_as_uint64()
  }
}

///|
fn gcd_u64(a : UInt64, b : UInt64) -> UInt64 {
  let mut x = a
  let mut y = b
  while y != 0UL {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn gcd(a : Int64, b : Int64) -> Int64 {
  let g = gcd_u64(abs_u64(a), abs_u64(b))
  if g > INT64_MAX_U64 {
    panic()
  }
  g.reinterpret_as_int64()
}

///|
fn mul_u64_wide(a : UInt64, b : UInt64) -> U128 {
  let mask : UInt64 = 0xFFFFFFFFUL
  let a_lo = a & mask
  let a_hi = a >> 32
  let b_lo = b & mask
  let b_hi = b >> 32
  let p0 = a_lo * b_lo
  let p1 = a_lo * b_hi
  let p2 = a_hi * b_lo
  let p3 = a_hi * b_hi
  let mid = (p0 >> 32) + (p1 & mask) + (p2 & mask)
  let lo = (p0 & mask) | (mid << 32)
  let hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32)
  { hi, lo, }
}

///|
fn add_u128(a : U128, b : U128) -> U128 {
  let lo = a.lo + b.lo
  let carry = if lo < a.lo { 1UL } else { 0UL }
  { hi: a.hi + b.hi + carry, lo, }
}

///|
fn sub_u128(a : U128, b : U128) -> U128 {
  let lo = a.lo - b.lo
  let borrow = if a.lo < b.lo { 1UL } else { 0UL }
  { hi: a.hi - b.hi - borrow, lo, }
}

///|
fn cmp_u128(a : U128, b : U128) -> Int32 {
  if a.hi < b.hi {
    -1
  } else if a.hi > b.hi {
    1
  } else if a.lo < b.lo {
    -1
  } else if a.lo > b.lo {
    1
  } else {
    0
  }
}

///|
fn divmod_u128_u64(v : U128, d : UInt64) -> DivMod128 {
  let q_hi = v.hi / d
  let mut rem = v.hi % d
  let mut q_lo = 0UL
  let mut i = 63
  while i >= 0 {
    let bit = (v.lo >> i) & 1UL
    let overflow = rem >= 0x8000000000000000UL
    rem = (rem << 1) | bit
    q_lo = q_lo << 1
    if overflow || rem >= d {
      rem = rem - d
      q_lo = q_lo | 1UL
    }
    i -= 1
  }
  { q_hi, q_lo, rem, }
}

///|
fn from_reduced_u64_raw(
  rn : UInt64,
  rd : UInt64,
  is_neg : Bool,
) -> CheckedRational {
  if rd == 0UL || rd > INT64_MAX_U64 {
    return checked_none()
  }
  if rn == 0UL {
    return checked_ok(rational_zero)
  }
  let den = rd.reinterpret_as_int64()
  if is_neg {
    if rn > INT64_MIN_ABS_U64 {
      return checked_none()
    }
    checked_ok({ num: (0UL - rn).reinterpret_as_int64(), den, })
  } else {
    if rn > INT64_MAX_U64 {
      return checked_none()
    }
    checked_ok({ num: rn.reinterpret_as_int64(), den, })
  }
}

///|
/// Construct a reduced `Rational`. Uses `panic()` rather than `abort(...)` so
/// native render hot paths (`Clock::position`, `StepCursor::step_phase`) stay
/// statically free of `moonbit_eprintln` / heap allocation symbols.
pub fn Rational::Rational(num : Int64, den : Int64) -> Rational {
  if den == 0L {
    panic()
  }
  if num == 0L {
    return rational_zero
  }
  let abs_n = abs_u64(num)
  let abs_d = abs_u64(den)
  let g = gcd_u64(abs_n, abs_d)
  let rn = abs_n / g
  let rd = abs_d / g
  let is_neg = (num < 0L) != (den < 0L)
  if rd > INT64_MAX_U64 {
    panic()
  }
  let d = rd.reinterpret_as_int64()
  if is_neg {
    if rn > INT64_MIN_ABS_U64 {
      panic()
    }
    { num: (0UL - rn).reinterpret_as_int64(), den: d, }
  } else {
    if rn > INT64_MAX_U64 {
      panic()
    }
    { num: rn.reinterpret_as_int64(), den: d, }
  }
}

///|
pub fn Rational::from_int(n : Int32) -> Rational {
  if n == 0 {
    rational_zero
  } else if n == 1 {
    rational_one
  } else {
    { num: n.to_int64(), den: 1L, }
  }
}

///|
pub fn Rational::to_double(self : Rational) -> Double {
  self.num.to_double() / self.den.to_double()
}

///|
fn checked_neg_raw(self : Rational) -> CheckedRational {
  if self.num == INT64_MIN_I64 {
    checked_none()
  } else {
    checked_ok({ num: -self.num, den: self.den, })
  }
}

///|
/// Checked negation: returns `None` only when `self.num == Int64::min_value`.
pub fn Rational::checked_neg(self : Rational) -> Rational? {
  checked_neg_raw(self).to_option()
}

///|
fn checked_add_raw(a : Rational, b : Rational, sub : Bool) -> CheckedRational {
  if b.num == 0L {
    return checked_ok(a)
  }
  if a.num == 0L {
    return if sub { checked_neg_raw(b) } else { checked_ok(b) }
  }
  let a_neg = a.num < 0L
  let b_neg = if sub { b.num > 0L } else { b.num < 0L }
  let abs_an = abs_u64(a.num)
  let abs_bn = abs_u64(b.num)
  let ad = a.den.reinterpret_as_uint64()
  let bd = b.den.reinterpret_as_uint64()
  let common = gcd_u64(ad, bd)
  let ad_red = ad / common
  let bd_red = bd / common
  // Fast 64-bit path when all multiplicands fit in 31 bits: each product is
  // < 2^62 and their sum is < 2^63, so no 128-bit intermediate is needed.
  if (abs_an | bd_red | abs_bn | ad_red) <= FAST_PART_LIMIT {
    let lhs = abs_an * bd_red
    let rhs = abs_bn * ad_red
    let mut num = 0UL
    let mut res_neg = false
    if a_neg == b_neg {
      num = lhs + rhs
      res_neg = a_neg
    } else if lhs == rhs {
      return checked_ok(rational_zero)
    } else if lhs > rhs {
      num = lhs - rhs
      res_neg = a_neg
    } else {
      num = rhs - lhs
      res_neg = b_neg
    }
    let cancel = gcd_u64(num, common)
    let rn = num / cancel
    let bd_cancel = bd / cancel
    if ad_red > INT64_MAX_U64 / bd_cancel {
      return checked_none()
    }
    return from_reduced_u64_raw(rn, ad_red * bd_cancel, res_neg)
  }
  // Exact 128-bit path: |a.num| * bd_red + |b.num| * ad_red < 2^127, so it
  // always fits in unsigned 128-bit without overflow.
  let lhs = mul_u64_wide(abs_an, bd_red)
  let rhs = mul_u64_wide(abs_bn, ad_red)
  let mut sum : U128 = { hi: 0UL, lo: 0UL, }
  let mut res_neg = false
  if a_neg == b_neg {
    sum = add_u128(lhs, rhs)
    res_neg = a_neg
  } else {
    let cmp = cmp_u128(lhs, rhs)
    if cmp == 0 {
      return checked_ok(rational_zero)
    } else if cmp > 0 {
      sum = sub_u128(lhs, rhs)
      res_neg = a_neg
    } else {
      sum = sub_u128(rhs, lhs)
      res_neg = b_neg
    }
  }
  if sum.hi == 0UL {
    let cancel = gcd_u64(sum.lo, common)
    let rn = sum.lo / cancel
    let bd_cancel = bd / cancel
    if ad_red > INT64_MAX_U64 / bd_cancel {
      return checked_none()
    }
    from_reduced_u64_raw(rn, ad_red * bd_cancel, res_neg)
  } else {
    if common == 1UL {
      return checked_none()
    }
    let dm1 = divmod_u128_u64(sum, common)
    let cancel = gcd_u64(dm1.rem, common)
    let dm2 = divmod_u128_u64(sum, cancel)
    if dm2.q_hi != 0UL {
      return checked_none()
    }
    let bd_cancel = bd / cancel
    if ad_red > INT64_MAX_U64 / bd_cancel {
      return checked_none()
    }
    from_reduced_u64_raw(dm2.q_lo, ad_red * bd_cancel, res_neg)
  }
}

///|
/// Checked addition: returns `None` when the exact reduced sum does not fit
/// in `Int64`.
pub fn Rational::checked_add(self : Rational, other : Rational) -> Rational? {
  checked_add_raw(self, other, false).to_option()
}

///|
/// Checked subtraction: returns `None` when the exact reduced difference does
/// not fit in `Int64`.
pub fn Rational::checked_sub(self : Rational, other : Rational) -> Rational? {
  checked_add_raw(self, other, true).to_option()
}

///|
fn checked_mul_raw(self : Rational, other : Rational) -> CheckedRational {
  if self.num == 0L || other.num == 0L {
    return checked_ok(rational_zero)
  }
  if other.num == 1L && other.den == 1L {
    return checked_ok(self)
  }
  if self.num == 1L && self.den == 1L {
    return checked_ok(other)
  }
  let abs_sn = abs_u64(self.num)
  let abs_on = abs_u64(other.num)
  let abs_sd = self.den.reinterpret_as_uint64()
  let abs_od = other.den.reinterpret_as_uint64()
  let left = gcd_u64(abs_sn, abs_od)
  let right = gcd_u64(abs_on, abs_sd)
  let is_neg = (self.num < 0L) != (other.num < 0L)
  let rn_a = abs_sn / left
  let rn_b = abs_on / right
  let rd_a = abs_sd / right
  let rd_b = abs_od / left
  let max_rn = if is_neg { INT64_MIN_ABS_U64 } else { INT64_MAX_U64 }
  if rn_a > max_rn / rn_b || rd_a > INT64_MAX_U64 / rd_b {
    return checked_none()
  }
  from_reduced_u64_raw(rn_a * rn_b, rd_a * rd_b, is_neg)
}

///|
/// Checked multiplication with pre-multiplication cross-cancellation: returns
/// `None` when the exact reduced product does not fit in `Int64`.
pub fn Rational::checked_mul(self : Rational, other : Rational) -> Rational? {
  checked_mul_raw(self, other).to_option()
}

///|
fn checked_div_raw(self : Rational, other : Rational) -> CheckedRational {
  if other.num == 0L {
    return checked_none()
  }
  if self.num == 0L {
    return checked_ok(rational_zero)
  }
  if other.num == 1L && other.den == 1L {
    return checked_ok(self)
  }
  let abs_sn = abs_u64(self.num)
  let abs_on = abs_u64(other.num)
  let abs_sd = self.den.reinterpret_as_uint64()
  let abs_od = other.den.reinterpret_as_uint64()
  let left = gcd_u64(abs_sn, abs_on)
  let right = gcd_u64(abs_sd, abs_od)
  let is_neg = (self.num < 0L) != (other.num < 0L)
  let rn_a = abs_sn / left
  let rn_b = abs_od / right
  let rd_a = abs_sd / right
  let rd_b = abs_on / left
  let max_rn = if is_neg { INT64_MIN_ABS_U64 } else { INT64_MAX_U64 }
  if rn_a > max_rn / rn_b || rd_a > INT64_MAX_U64 / rd_b {
    return checked_none()
  }
  from_reduced_u64_raw(rn_a * rn_b, rd_a * rd_b, is_neg)
}

///|
/// Checked division with pre-multiplication cross-cancellation: returns `None`
/// on division by zero or when the exact reduced quotient does not fit in
/// `Int64`.
pub fn Rational::checked_div(self : Rational, other : Rational) -> Rational? {
  checked_div_raw(self, other).to_option()
}

///|
pub impl Add for Rational with fn add(self : Rational, other : Rational) -> Rational {
  let r = checked_add_raw(self, other, false)
  if !r.ok {
    panic()
  }
  r.val
}

///|
pub impl Sub for Rational with fn sub(self : Rational, other : Rational) -> Rational {
  let r = checked_add_raw(self, other, true)
  if !r.ok {
    panic()
  }
  r.val
}

///|
pub impl Mul for Rational with fn mul(self : Rational, other : Rational) -> Rational {
  let r = checked_mul_raw(self, other)
  if !r.ok {
    panic()
  }
  r.val
}

///|
pub impl Div for Rational with fn div(self : Rational, other : Rational) -> Rational {
  let r = checked_div_raw(self, other)
  if !r.ok {
    panic()
  }
  r.val
}

///|
/// Compare `self` with exact fraction `num / den` (`den > 0`), without
/// constructing a `Rational`.
pub fn Rational::compare_fraction(
  self : Rational,
  num : Int64,
  den : Int64,
) -> Int32 {
  if den <= 0L {
    panic()
  }
  if self.den == den {
    return if self.num < num { -1 } else if self.num > num { 1 } else { 0 }
  }
  for an = self.num, ad = self.den, bn = num, bd = den, direction = 1 {
    let ar = an % ad
    let br = bn % bd
    let aq = an / ad - (if ar < 0L { 1L } else { 0L })
    let bq = bn / bd - (if br < 0L { 1L } else { 0L })
    if aq < bq {
      break -direction
    }
    if aq > bq {
      break direction
    }
    let ar = if ar < 0L { ar + ad } else { ar }
    let br = if br < 0L { br + bd } else { br }
    if ar == 0L || br == 0L {
      break if ar == br { 0 } else if ar == 0L { -direction } else { direction }
    }
    continue ad, ar, bd, br, -direction
  }
}

///|
// Compare integer parts, then reciprocal remainders with reversed ordering.
// Euclidean division terminates without an overflowing cross-product.
pub impl Compare for Rational with fn compare(self : Rational, other : Rational) -> Int32 {
  self.compare_fraction(other.num, other.den)
}

///|
fn checked_mul(a : Int64, b : Int64) -> Int64? {
  if a != 0L && b > 9223372036854775807L / a {
    None
  } else {
    Some(a * b)
  }
}

///|
/// The least common multiple of two positive fractions: the shortest span that
/// whole multiples of both fill.
pub fn Rational::lcm(self : Rational, other : Rational) -> Rational? {
  guard self.num > 0L && other.num > 0L else { return None }
  // For reduced fractions, lcm(p/q, r/s) = lcm(p, r) / gcd(q, s).
  checked_mul(self.num / gcd(self.num, other.num), other.num).map(num => {
    Rational(num, gcd(self.den, other.den))
  })
}

///|
pub fn Rational::floor(self : Rational) -> Int64 {
  let quotient = self.num / self.den
  if self.num % self.den < 0L {
    quotient - 1L
  } else {
    quotient
  }
}

///|
pub extend Rational with Add::{add}

///|
pub extend Rational with Compare::{lt, le, ge, compare, gt}

///|
pub extend Rational with Div::{div}

///|
pub extend Rational with Mul::{mul}

///|
pub extend Rational with Show::{to_string, output}

///|
pub extend Rational with Sub::{sub}
