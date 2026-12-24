///|
/// A register holding a floor cycle and a reduced phase in [0, 1).
/// A failed operation leaves the input untouched. The score kernel owns a
/// fixed set of registers. Offline callers can copy one for each branch.
pub struct Position {
  mut c : Int64
  mut num : Int64
  mut den : Int64
}

///|
const MAX : Int64 = 9223372036854775807L

///|
const MIN : Int64 = -9223372036854775808L

///|
fn can_add(a : Int64, b : Int64) -> Bool {
  let sum = a + b
  ((a ^ sum) & (b ^ sum)) >= 0L
}

///|
fn can_sub(a : Int64, b : Int64) -> Bool {
  ((a ^ b) & (a ^ (a - b))) >= 0L
}

///|
/// All scale factors and grid widths are positive.
fn can_mul(a : Int64, b : Int64) -> Bool {
  if b == 1L {
    return true
  }
  let abs_a = if a < 0L {
    (-a).reinterpret_as_uint64()
  } else {
    a.reinterpret_as_uint64()
  }
  if (abs_a | b.reinterpret_as_uint64()) <= 0x7FFF_FFFFUL {
    return true
  }
  a >= MIN / b && a <= MAX / b
}

///|
/// Binary GCD (Stein's algorithm): avoids 64-bit integer division.
pub fn gcd(n : Int64, d : Int64) -> Int64 {
  let mut u = if n < 0L {
    (-n).reinterpret_as_uint64()
  } else {
    n.reinterpret_as_uint64()
  }
  let mut v = if d < 0L {
    (-d).reinterpret_as_uint64()
  } else {
    d.reinterpret_as_uint64()
  }
  if u == 0UL {
    return v.reinterpret_as_int64()
  }
  if v == 0UL {
    return u.reinterpret_as_int64()
  }
  let shift = (u | v).ctz()
  u = u >> u.ctz()
  while v != 0UL {
    v = v >> v.ctz()
    if u > v {
      let tmp = u
      u = v
      v = tmp
    }
    v = v - u
  }
  (u << shift).reinterpret_as_int64()
}

///|
pub fn Position::Position() -> Position {
  { c: 0L, num: 0L, den: 1L, }
}

///|
pub fn Position::copy(self : Position) -> Position {
  { c: self.c, num: self.num, den: self.den, }
}

///|
/// Load an already normalized position.
pub fn Position::mixed(
  self : Position,
  c : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  self.c = c
  self.num = num
  self.den = den
}

///|
/// Load a reduced fraction with a positive denominator.
pub fn Position::set(self : Position, n : Int64, d : Int64) -> Unit {
  let r = n % d
  if r < 0L {
    self.mixed(n / d - 1L, r + d, d)
  } else {
    self.mixed(n / d, r, d)
  }
}

///|
pub fn Position::from_tick(self : Position, tick : Int64, grid : Int64) -> Unit {
  let g = gcd(tick, grid)
  if g == 1L {
    self.set(tick, grid)
  } else {
    self.set(tick / g, grid / g)
  }
}

///|
/// Rejoin only at a boundary that requires a single signed numerator.
pub fn Position::fits_fraction(self : Position) -> Bool {
  if self.c < 0L {
    can_mul(self.c + 1L, self.den) &&
    can_sub((self.c + 1L) * self.den, self.den - self.num)
  } else {
    can_mul(self.c, self.den) && can_add(self.c * self.den, self.num)
  }
}

///|
pub fn Position::numerator(self : Position) -> Int64 {
  if self.c < 0L {
    (self.c + 1L) * self.den - (self.den - self.num)
  } else {
    self.c * self.den + self.num
  }
}

///|
/// The display coordinate in an integral source frame. Reduce the cycle
/// before converting the phase, even after the clock passes 2^53 ticks.
pub fn Position::within(self : Position, cycles : Int64) -> Double {
  let cycle = rotation(self.c, cycles)
  let d = self.den.to_double()
  (cycle.to_double() * d + self.num.to_double()) / d
}

///|
pub fn Position::cycle(self : Position, before : Bool) -> Int64 {
  if before && self.num == 0L {
    self.c - 1L
  } else {
    self.c
  }
}

///|
pub fn Position::phase(self : Position, before : Bool) -> Int64 {
  if before && self.num == 0L {
    self.den
  } else {
    self.num
  }
}

///|
/// Reflect around the middle of the anchor cycle. Its own inverse.
pub fn Position::try_reflect(self : Position, anchor~ : Int64) -> Bool {
  guard can_sub(self.c, anchor) else { return false }
  let delta = self.c - anchor
  guard can_sub(anchor, delta) else { return false }
  let c = anchor - delta
  if self.num == 0L {
    guard c < MAX else { return false }
    self.mixed(c + 1L, 0L, 1L)
  } else {
    self.mixed(c, self.den - self.num, self.den)
  }
  true
}

///|
/// Relative to anchor, child = (n * parent + offset) / d. Split off whole
/// cycles before multiplying. After cancelling g the remaining phase is
/// coprime to h, so only factors of d can remain common.
pub fn Position::try_retime(
  self : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
) -> Bool {
  let n = rate_num
  let d = rate_den
  guard can_sub(self.c, anchor) else { return false }
  let delta = self.c - anchor
  guard n > 0L && d > 0L else { return false }
  if n == d && offset == 0L {
    return true
  }
  guard can_mul(delta % d, n) && can_add(delta % d * n, offset) else {
    return false
  }
  let rem = delta % d * n + offset
  let g = gcd(n, self.den)
  let h = if g == 1L { self.den } else { self.den / g }
  let n_red = if g == 1L { n } else { n / g }
  guard can_mul(d, h) && can_mul(self.num, n_red) else { return false }
  let a = rem % d * h
  let b = self.num * n_red
  guard can_add(a, b) else { return false }
  let x = a + b
  let y = d * h
  let raw = x % y
  let p = if raw < 0L { raw + y } else { raw }
  let reduce = gcd(p, d)
  guard can_mul(delta / d, n) && can_add(delta / d * n, rem / d) else {
    return false
  }
  let cycles = delta / d * n + rem / d
  let extra = x / y - (if raw < 0L { 1L } else { 0L })
  guard can_add(cycles, extra) && can_add(anchor, cycles + extra) else {
    return false
  }
  if reduce == 1L {
    self.mixed(anchor + (cycles + extra), p, y)
  } else {
    self.mixed(anchor + (cycles + extra), p / reduce, y / reduce)
  }
  true
}

///|
/// Translate by a rational origin on a common phase grid before computing
/// one-shot age or changing the local rate. The origin may be unreduced.
pub fn Position::try_shift(
  self : Position,
  n : Int64,
  d : Int64,
  subtract~ : Bool,
) -> Bool {
  if n == 0L {
    return true
  }
  let g_den = gcd(self.den, d)
  let h = if g_den == 1L { self.den } else { self.den / g_den }
  guard can_mul(h, d) else { return false }
  let grid = h * d
  let r = n % d
  let whole = if r < 0L { n / d - 1L } else { n / d }
  let a = self.num * (if g_den == 1L { d } else { d / g_den })
  let b = (if r < 0L { r + d } else { r }) * h
  let base = if subtract {
    guard can_sub(self.c, whole) else { return false }
    self.c - whole
  } else {
    guard can_add(self.c, whole) else { return false }
    self.c + whole
  }
  // Subtract the complement for addition so the phase never exceeds grid.
  let p = if subtract { a - b } else { a - (grid - b) }
  let carry = if subtract {
    if p < 0L {
      -1L
    } else {
      0L
    }
  } else if p < 0L {
    0L
  } else {
    1L
  }
  guard can_add(base, carry) else { return false }
  let phase = if p < 0L { p + grid } else { p }
  let g = gcd(phase, grid)
  if g == 1L {
    self.mixed(base + carry, phase, grid)
  } else {
    self.mixed(base + carry, phase / g, grid / g)
  }
  true
}

///|
pub fn rotation(cycle : Int64, n : Int64) -> Int64 {
  let r = cycle % n
  if r < 0L {
    r + n
  } else {
    r
  }
}

///|
/// Cycle offset mapping output `cycle` to `start + (cycle mod cycles)`.
pub fn loop_offset(cycle : Int64, start : Int64, cycles : Int64) -> Int64 {
  start + rotation(cycle, cycles) - cycle
}

///|
/// Compare phase / den with bound / total without forming a signed product.
pub fn compare_slot(
  phase : Int64,
  total : Int64,
  den : Int64,
  bound : Int64,
) -> Int32 {
  let hi = wide_high(phase, total).compare(wide_high(den, bound))
  if hi != 0 {
    hi
  } else {
    (phase * total)
    .reinterpret_as_uint64()
    .compare((den * bound).reinterpret_as_uint64())
  }
}
