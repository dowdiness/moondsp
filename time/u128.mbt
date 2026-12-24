///|
/// Unboxed unsigned 128-bit integer for exact, zero-allocation intermediate
/// rational arithmetic.
#valtype
priv struct U128 {
  hi : UInt64
  lo : UInt64
}

///|
/// Unboxed quotient and remainder from dividing a `U128` by a `UInt64`.
#valtype
priv struct DivMod128 {
  quotient_hi : UInt64
  quotient_lo : UInt64
  remainder : UInt64
}

///|
fn U128::from_product(left : UInt64, right : UInt64) -> U128 {
  if (left | right) <= 0xFFFF_FFFFUL {
    return { hi: 0UL, lo: left * right, }
  }
  let low_mask : UInt64 = 0xFFFFFFFFUL
  let left_lo = left & low_mask
  let left_hi = left >> 32
  let right_lo = right & low_mask
  let right_hi = right >> 32
  let p0 = left_lo * right_lo
  let p1 = left_lo * right_hi
  let p2 = left_hi * right_lo
  let p3 = left_hi * right_hi
  let mid = (p0 >> 32) + (p1 & low_mask) + (p2 & low_mask)
  let lo = (p0 & low_mask) | (mid << 32)
  let hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32)
  { hi, lo, }
}

///|
fn U128::add(self : U128, other : U128) -> U128 {
  let lo = self.lo + other.lo
  let carry = if lo < self.lo { 1UL } else { 0UL }
  { hi: self.hi + other.hi + carry, lo, }
}

///|
fn U128::sub(self : U128, other : U128) -> U128 {
  let lo = self.lo - other.lo
  let borrow = if self.lo < other.lo { 1UL } else { 0UL }
  { hi: self.hi - other.hi - borrow, lo, }
}

///|
fn U128::compare(self : U128, other : U128) -> Int32 {
  if self.hi < other.hi {
    -1
  } else if self.hi > other.hi {
    1
  } else if self.lo < other.lo {
    -1
  } else if self.lo > other.lo {
    1
  } else {
    0
  }
}

///|
fn U128::divmod(self : U128, divisor : UInt64) -> DivMod128 {
  let quotient_hi = self.hi / divisor
  let mut remainder = self.hi % divisor
  let mut quotient_lo = 0UL
  let mut bit_index = 63
  while bit_index >= 0 {
    let bit = (self.lo >> bit_index) & 1UL
    let will_overflow = remainder >= 0x8000_0000_0000_0000UL
    remainder = (remainder << 1) | bit
    quotient_lo = quotient_lo << 1
    if will_overflow || remainder >= divisor {
      remainder = remainder - divisor
      quotient_lo = quotient_lo | 1UL
    }
    bit_index -= 1
  }
  { quotient_hi, quotient_lo, remainder, }
}
