///|
/// A register holding a floor cycle and a reduced phase in [0, 1).
/// A failed operation leaves the input untouched. The score kernel owns a
/// fixed set of registers. Offline callers can copy one for each branch.
pub struct Position {
  mut cycle : Int64
  mut num : Int64
  mut den : Int64
}

///|
/// Which side of a boundary between two cycles or steps is meant. Time that runs
/// backwards comes to a boundary from above, and so what is there is what ends there.
#derive(Eq)
pub(all) enum BoundarySide {
  /// What ends at the boundary.
  Before
  /// What starts there.
  After
}

///|
/// The side that a mirror makes of it.
pub fn BoundarySide::flipped(self : BoundarySide) -> BoundarySide {
  match self {
    Before => After
    After => Before
  }
}

///|
const MIN_TIME : Int64 = -MAX_TIME - 1L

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
  a >= MIN_TIME / b && a <= MAX_TIME / b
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
  { cycle: 0L, num: 0L, den: 1L, }
}

///|
pub fn Position::copy(self : Position) -> Position {
  { cycle: self.cycle, num: self.num, den: self.den, }
}

///|
/// Load an already normalized position.
pub fn Position::set_cycle(
  self : Position,
  c : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  self.cycle = c
  self.num = num
  self.den = den
}

///|
pub fn Position::copy_from(self : Position, other : Position) -> Unit {
  self.set_cycle(other.cycle, other.num, other.den)
}

///|
pub fn Position::is_at(self : Position, other : Position) -> Bool {
  self.cycle == other.cycle && self.num == other.num && self.den == other.den
}

///|
/// Load a reduced fraction with a positive denominator.
pub fn Position::set_fraction(self : Position, n : Int64, d : Int64) -> Unit {
  let r = n % d
  if r < 0L {
    self.set_cycle(n / d - 1L, r + d, d)
  } else {
    self.set_cycle(n / d, r, d)
  }
}

///|
pub fn Position::from_tick(self : Position, tick : Int64, grid : Int64) -> Unit {
  let g = gcd(tick, grid)
  if g == 1L {
    self.set_fraction(tick, grid)
  } else {
    self.set_fraction(tick / g, grid / g)
  }
}

///|
/// Rejoin only at a boundary that requires a single signed numerator.
pub fn Position::fits_fraction(self : Position) -> Bool {
  if self.cycle < 0L {
    can_mul(self.cycle + 1L, self.den) &&
    can_sub((self.cycle + 1L) * self.den, self.den - self.num)
  } else {
    can_mul(self.cycle, self.den) && can_add(self.cycle * self.den, self.num)
  }
}

///|
pub fn Position::numerator(self : Position) -> Int64 {
  if self.cycle < 0L {
    (self.cycle + 1L) * self.den - (self.den - self.num)
  } else {
    self.cycle * self.den + self.num
  }
}

///|
/// The display coordinate in an integral source frame. Reduce the cycle
/// before converting the phase, even after the clock passes 2^53 ticks.
pub fn Position::within(self : Position, cycles : Int64) -> Double {
  let cycle = rotation(self.cycle, cycles)
  let d = self.den.to_double()
  (cycle.to_double() * d + self.num.to_double()) / d
}

///|
/// The cycle that it is in. A boundary is in the one that `side` says.
pub fn Position::cycle_at(self : Position, side : BoundarySide) -> Int64 {
  if side is Before && self.num == 0L {
    self.cycle - 1L
  } else {
    self.cycle
  }
}

///|
/// How far it is in that cycle, over `den`.
pub fn Position::phase_at(self : Position, side : BoundarySide) -> Int64 {
  if side is Before && self.num == 0L {
    self.den
  } else {
    self.num
  }
}

///|
/// Reflect around the middle of the anchor cycle. Its own inverse.
pub fn Position::try_mirror(self : Position, anchor~ : Int64) -> Bool {
  guard can_sub(self.cycle, anchor) else { return false }
  let delta = self.cycle - anchor
  guard can_sub(anchor, delta) else { return false }
  let c = anchor - delta
  if self.num == 0L {
    guard c < MAX_TIME else { return false }
    self.set_cycle(c + 1L, 0L, 1L)
  } else {
    self.set_cycle(c, self.den - self.num, self.den)
  }
  true
}

///|
/// Relative to anchor, child = (n * parent + offset) / d. Split off whole
/// cycles before multiplying. After cancelling g the remaining phase is
/// coprime to h, so only factors of d can remain common.
pub fn Position::try_change_rate(
  self : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
) -> Bool {
  let n = rate_num
  let d = rate_den
  guard can_sub(self.cycle, anchor) else { return false }
  let delta = self.cycle - anchor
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
    self.set_cycle(anchor + (cycles + extra), p, y)
  } else {
    self.set_cycle(anchor + (cycles + extra), p / reduce, y / reduce)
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
    guard can_sub(self.cycle, whole) else { return false }
    self.cycle - whole
  } else {
    guard can_add(self.cycle, whole) else { return false }
    self.cycle + whole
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
    self.set_cycle(base + carry, phase, grid)
  } else {
    self.set_cycle(base + carry, phase / g, grid / g)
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
/// One of some parts that play in turn: it plays the cycles `start..end` of each `lap`.
#valtype
pub(all) struct Turn {
  start : Int64
  end : Int64
  lap : Int64
}

///|
/// How often the turn has come before the one of `cycle`. After the end of a turn it is
/// still that one, until the next starts.
pub fn Turn::count(self : Turn, cycle : Int64) -> Int64 {
  let since = cycle - self.start
  (since - rotation(since, self.lap)) / self.lap
}

///|
/// The part counts only the cycles of its turns, and goes on where it stopped: this is the
/// one that it plays in `cycle`. After the end of a turn it counts on.
pub fn Turn::own_cycle(self : Turn, cycle : Int64) -> Int64 {
  let { start, end, lap, } = self
  cycle - start - self.count(cycle) * (lap - (end - start))
}

///|
/// The cycles from `earlier` to this one, or 0.0 before it. The phases can have any grids:
/// their difference is formed in 128 bits, and is exact until it becomes a `Double`.
pub fn Position::since(self : Position, earlier : Position) -> Double {
  let mut whole = self.cycle - earlier.cycle
  // The phases on the grid `self.den * earlier.den`.
  let mut high = wide_high(self.num, earlier.den)
  let mut low = (self.num * earlier.den).reinterpret_as_uint64()
  let less_high = wide_high(earlier.num, self.den)
  let less_low = (earlier.num * self.den).reinterpret_as_uint64()
  let grid_high = wide_high(self.den, earlier.den)
  let grid_low = (self.den * earlier.den).reinterpret_as_uint64()
  if high < less_high || (high == less_high && low < less_low) {
    whole -= 1L
    let sum = low + grid_low
    high = high + grid_high + (if sum < low { 1UL } else { 0UL })
    low = sum
  }
  guard whole >= 0L else { return 0.0 }
  high = high - less_high - (if low < less_low { 1UL } else { 0UL })
  low = low - less_low
  let two_to_64 = 18446744073709551616.0
  let phase = high.to_double() * two_to_64 + low.to_double()
  let grid = grid_high.to_double() * two_to_64 + grid_low.to_double()
  (whole.to_double() * grid + phase) / grid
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
