///|
/// Exact fraction for musical time. Int64 numerator and denominator.
///
/// WHY Int64: MoonBit Int is 32-bit. Cross-multiplication for comparison
/// and nested fast/slow transforms overflow 32-bit quickly in live sessions.
///
/// Invariants (enforced by Rational):
/// - den is always positive (sign lives in num)
/// - num/den is always in lowest terms (GCD-reduced)
/// Arithmetic cancels common factors before multiplying. Results must still
/// fit Int64; comparisons avoid cross-products entirely.
#derive(Eq, Debug)
pub struct Rational {
  num : Int64
  den : Int64
}

///|
pub impl Show for Rational with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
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
fn gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = abs_u64(a)
  let mut y = abs_u64(b)
  while y != 0UL {
    let t = y
    y = x % y
    x = t
  }
  x.reinterpret_as_int64()
}

///|
pub fn Rational::Rational(num : Int64, den : Int64) -> Rational {
  if den == 0L {
    abort("Rational: denominator cannot be zero")
  }
  let g = gcd(num, den)
  let n = num / g
  let d = den / g
  // normalize sign: den always positive
  if d < 0L {
    { num: -n, den: -d, }
  } else {
    { num: n, den: d, }
  }
}

///|
pub fn Rational::from_int(n : Int32) -> Rational {
  { num: n.to_int64(), den: 1L, }
}

///|
pub fn Rational::to_double(self : Rational) -> Double {
  self.num.to_double() / self.den.to_double()
}

///|
pub impl Add for Rational with fn add(self : Rational, other : Rational) -> Rational {
  if other.num == 0L {
    return self
  }
  if self.num == 0L {
    return other
  }
  let common = gcd(self.den, other.den)
  let num = self.num * (other.den / common) + other.num * (self.den / common)
  if num == 0L {
    return { num: 0L, den: 1L, }
  }
  let cancel = gcd(num, common)
  { num: num / cancel, den: self.den / common * (other.den / cancel), }
}

///|
pub impl Sub for Rational with fn sub(self : Rational, other : Rational) -> Rational {
  if other.num == 0L {
    return self
  }
  let common = gcd(self.den, other.den)
  let num = self.num * (other.den / common) - other.num * (self.den / common)
  if num == 0L {
    return { num: 0L, den: 1L, }
  }
  let cancel = gcd(num, common)
  { num: num / cancel, den: self.den / common * (other.den / cancel), }
}

///|
pub impl Mul for Rational with fn mul(self : Rational, other : Rational) -> Rational {
  if self.num == 0L || other.num == 0L {
    return { num: 0L, den: 1L, }
  }
  if other.num == 1L && other.den == 1L {
    return self
  }
  if self.num == 1L && self.den == 1L {
    return other
  }
  let left = gcd(self.num, other.den)
  let right = gcd(other.num, self.den)
  {
    num: self.num / left * (other.num / right),
    den: self.den / right * (other.den / left),
  }
}

///|
pub impl Div for Rational with fn div(self : Rational, other : Rational) -> Rational {
  if other.num == 0L {
    abort("Rational: division by zero")
  }
  if self.num == 0L {
    return { num: 0L, den: 1L, }
  }
  if other.num == 1L && other.den == 1L {
    return self
  }
  let left = gcd(self.num, other.num)
  let right = gcd(self.den, other.den)
  let num = self.num / left * (other.den / right)
  let den = self.den / right * (other.num / left)
  if den < 0L {
    { num: -num, den: -den, }
  } else {
    { num, den, }
  }
}

///|
// Compare integer parts, then reciprocal remainders with reversed ordering.
// Euclidean division terminates without an overflowing cross-product.
pub impl Compare for Rational with fn compare(self : Rational, other : Rational) -> Int32 {
  if self.den == other.den {
    return if self.num < other.num {
      -1
    } else if self.num > other.num {
      1
    } else {
      0
    }
  }
  for an = self.num, ad = self.den, bn = other.num, bd = other.den, direction = 1 {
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
fn Rational::checked_div(self : Rational, other : Rational) -> Rational? {
  let left = gcd(self.num, other.num)
  let right = gcd(self.den, other.den)
  guard checked_mul(self.num / left, other.den / right) is Some(num) &&
    checked_mul(self.den / right, other.num / left) is Some(den) else {
    return None
  }
  Some(Rational(num, den))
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
pub extend Rational with Compare::{op_lt, op_le, op_ge, compare, op_gt}

///|
pub extend Rational with Debug::{to_repr}

///|
pub extend Rational with Div::{div}

///|
pub extend Rational with Eq::{not_equal, equal}

///|
pub extend Rational with Mul::{mul}

///|
pub extend Rational with Show::{to_string, output}

///|
pub extend Rational with Sub::{sub}
