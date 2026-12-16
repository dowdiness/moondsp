///|
pub const DEPTH_LIMIT : Int32 = 64

///|
pub const SCORE_GROWTH : Int64 = 10000000L

///|
/// Floor cycle plus reduced phase in [0,1). Even a legal transport tick
/// can have an unrepresentable absolute numerator after a rate change.
struct BusTime {
  mut c : Int64
  mut num : Int64
  mut den : Int64
}

///|
pub const BUS_MAX : Int64 = 9223372036854775807L

///|
pub fn bus_gcd(n : Int64, d : Int64) -> Int64 {
  let mut x = n
  let mut y = d
  while y != 0L {
    let r = x % y
    x = y
    y = r
  }
  x.abs()
}

///|
fn BusTime::BusTime() -> BusTime {
  { c: 0L, num: 0L, den: 1L, }
}

///|
fn BusTime::set(self : BusTime, n : Int64, d : Int64) -> Unit {
  let r = n % d
  self.mixed(
    n / d - (if r < 0L { 1L } else { 0L }),
    if r < 0L {
      r + d
    } else {
      r
    },
    d,
  )
}

///|
fn BusTime::mixed(self : BusTime, c : Int64, p : Int64, d : Int64) -> Unit {
  self.c = c
  self.num = p
  self.den = d
}

///|
/// Only whole event boundaries, never clipped tick positions.
fn BusTime::onset_numerator(self : BusTime) -> Int64 {
  if self.c < 0L {
    (self.c + 1L) * self.den - (self.den - self.num)
  } else {
    self.c * self.den + self.num
  }
}

///|
/// Scale relative to the slot's cycle. Split the quotient before either
/// multiplication. After cancelling g, the phase is coprime to h, so only
/// factors of d can remain common. Reflection preserves the phase grid.
fn BusTime::map(
  self : BusTime,
  n : Int64,
  d : Int64,
  z : Int64,
  anchor : Int64,
) -> Unit {
  if n == -1L {
    self.c = anchor + (anchor - self.c)
    if self.num == 0L {
      self.c += 1L
    } else {
      self.num = self.den - self.num
    }
    return
  }
  if n == d && z == 0L {
    return
  }
  let delta = self.c - anchor
  let rem = delta % d * n + z
  let g = bus_gcd(n, self.den)
  let h = self.den / g
  let x = rem % d * h + self.num * (n / g)
  let y = d * h
  let raw = x % y
  let p = if raw < 0L { raw + y } else { raw }
  let reduce = bus_gcd(p, d)
  self.c = anchor +
    delta / d * n +
    rem / d +
    x / y -
    (if raw < 0L { 1L } else { 0L })
  self.num = p / reduce
  self.den = y / reduce
}

///|
fn BusTime::cycle(self : BusTime, before : Bool) -> Int64 {
  if before && self.num == 0L {
    self.c - 1L
  } else {
    self.c
  }
}

///|
fn rotation(cycle : Int64, n : Int64) -> Int64 {
  let r = cycle % n
  if r < 0L {
    r + n
  } else {
    r
  }
}

///|
/// Compare phase * total with den * bound. Both slot counts fit in
/// positive Int32, so the upper 63 bits of either 95-bit product fit Int64.
pub fn compare_slot(
  phase : Int64,
  total : Int64,
  den : Int64,
  bound : Int64,
) -> Int32 {
  let mask = 0xffffffffL
  let x = (phase & mask) * total
  let y = (den & mask) * bound
  let hi = ((phase >> 32) * total + (x >> 32)).compare(
    (den >> 32) * bound + (y >> 32),
  )
  if hi != 0 {
    hi
  } else {
    (x & mask).compare(y & mask)
  }
}

///|
/// A mirrored sample belongs to the preceding slot at an exact boundary.
fn BusTime::slot_index(
  self : BusTime,
  words : Image,
  op : Int32,
  before : Bool,
) -> Int32 {
  let weighted = words[op] == 14
  let count = if words[op] == 18 { words[op + 2] } else { words[op + 1] }
  let ends = op + 4 + words[op + 1]
  let total = (if weighted { words[ends + count - 1] } else { count }).to_int64()
  let phase = if before && self.num == 0L { self.den } else { self.num }
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = if weighted { words[ends + mid] } else { mid + 1 }
    let cmp = compare_slot(phase, total, self.den, end.to_int64())
    if cmp < 0 || (before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn BusTime::slot(
  self : BusTime,
  words : Image,
  op : Int32,
  before : Bool,
) -> Int32 {
  let lo = self.slot_index(words, op, before)
  let weighted = words[op] == 14
  let count = if words[op] == 18 { words[op + 2] } else { words[op + 1] }
  let ends = op + 4 + words[op + 1]
  let total = (if weighted { words[ends + count - 1] } else { count }).to_int64()
  let start = (if weighted && lo > 0 { words[ends + lo - 1] } else { lo }).to_int64()
  let width = if weighted { words[ends + lo].to_int64() - start } else { 1L }
  let cycle = self.cycle(before)
  self.map(total, width, -start, cycle)
  lo
}
