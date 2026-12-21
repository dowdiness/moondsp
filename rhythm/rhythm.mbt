///|
/// Maximum step count representable in a 128-bit `Rhythm`.
pub const MAX_STEPS : Int32 = 128

///|
/// Validation errors raised when constructing a `Rhythm`.
#derive(Eq, Debug)
pub(all) suberror RhythmError {
  NonPositiveSteps(Int32)
  StepsExceedLimit(Int32)
  NegativePulses(Int32)
  PulsesExceedSteps(Int32, Int32)
}

///|
#valtype
priv struct Bits128 {
  lo : UInt64
  hi : UInt64
}

///|
/// Fixed-width 128-bit cyclic rhythm mask for `1 <= steps <= 128`.
///
/// Bit `i` (LSB-first across `lo` then `hi`) is `1` when step `i` triggers.
/// Step queries (`hit`, `hit_rotated`, `rhythm[step]`) wrap modulo `steps`,
/// matching `rotated`. Queries are O(1), overflow-safe, and strictly
/// zero-allocation on native and WasmGC; `rotated` is O(1).
///
/// ```mbt check
/// test {
///   let tresillo = @rhythm.Rhythm::euclid(pulses=3, steps=8)
///   inspect(tresillo.pulses(), content="3")
///   inspect(tresillo.steps(), content="8")
///   inspect(tresillo[0], content="true")
///   inspect(tresillo[1], content="false")
///   inspect(tresillo[3], content="true")
///   inspect(tresillo[6], content="true")
///   inspect(tresillo[8], content="true")
///   inspect(tresillo[-2], content="true")
/// }
/// ```
#valtype
#derive(Eq, Hash, Debug)
pub struct Rhythm {
  priv steps : Int32
  priv lo : UInt64
  priv hi : UInt64
}

///|
fn shl128(b : Bits128, n : Int32) -> Bits128 {
  if n <= 0 {
    b
  } else if n < 64 {
    { lo: b.lo << n, hi: (b.hi << n) | (b.lo >> (64 - n)), }
  } else if n == 64 {
    { lo: 0UL, hi: b.lo, }
  } else if n < 128 {
    { lo: 0UL, hi: b.lo << (n - 64), }
  } else {
    { lo: 0UL, hi: 0UL, }
  }
}

///|
fn shr128(b : Bits128, n : Int32) -> Bits128 {
  if n <= 0 {
    b
  } else if n < 64 {
    { lo: (b.lo >> n) | (b.hi << (64 - n)), hi: b.hi >> n, }
  } else if n == 64 {
    { lo: b.hi, hi: 0UL, }
  } else if n < 128 {
    { lo: b.hi >> (n - 64), hi: 0UL, }
  } else {
    { lo: 0UL, hi: 0UL, }
  }
}

///|
fn width_mask128(steps : Int32) -> Bits128 {
  if steps < 64 {
    { lo: (1UL << steps) - 1UL, hi: 0UL, }
  } else if steps == 64 {
    { lo: 0xFFFF_FFFF_FFFF_FFFFUL, hi: 0UL, }
  } else if steps < 128 {
    { lo: 0xFFFF_FFFF_FFFF_FFFFUL, hi: (1UL << (steps - 64)) - 1UL, }
  } else {
    { lo: 0xFFFF_FFFF_FFFF_FFFFUL, hi: 0xFFFF_FFFF_FFFF_FFFFUL, }
  }
}

///|
fn normalize_step(index : Int32, steps : Int32) -> Int32 {
  let r = index % steps
  if r < 0 {
    r + steps
  } else {
    r
  }
}

///|
/// Rotate an LSB-first `steps`-bit pattern left by `r` steps (`0 <= r < steps`).
fn rotate_left128(b : Bits128, steps : Int32, r : Int32) -> Bits128 {
  if r == 0 || (b.lo == 0UL && b.hi == 0UL) {
    return b
  }
  let right = shr128(b, r)
  let left = shl128(b, steps - r)
  let mask = width_mask128(steps)
  { lo: (right.lo | left.lo) & mask.lo, hi: (right.hi | left.hi) & mask.hi, }
}

///|
/// Scalar Bjorklund algorithm producing an LSB-first 128-bit bitmask with zero
/// heap allocations. Requires `1 <= k < n <= 128`.
fn bjorklund128(k : Int32, n : Int32) -> Bits128 {
  let mut f : Bits128 = { lo: 1UL, hi: 0UL, }
  let mut f_len = 1
  let mut f_cnt = k
  let mut b : Bits128 = { lo: 0UL, hi: 0UL, }
  let mut b_len = 1
  let mut b_cnt = n - k
  while b_cnt > 1 {
    let pairs = if f_cnt < b_cnt { f_cnt } else { b_cnt }
    let sb = shl128(b, f_len)
    let merged : Bits128 = { lo: f.lo | sb.lo, hi: f.hi | sb.hi, }
    let merged_len = f_len + b_len
    if f_cnt > pairs {
      b = f
      b_len = f_len
      b_cnt = f_cnt - pairs
    } else {
      b_cnt = b_cnt - pairs
    }
    f = merged
    f_len = merged_len
    f_cnt = pairs
    if f_cnt <= 1 {
      break
    }
  }
  let mut lo = 0UL
  let mut hi = 0UL
  let mut pos = 0
  for _ in 0..<f_cnt {
    let s = shl128(f, pos)
    lo = lo | s.lo
    hi = hi | s.hi
    pos += f_len
  }
  for _ in 0..<b_cnt {
    let s = shl128(b, pos)
    lo = lo | s.lo
    hi = hi | s.hi
    pos += b_len
  }
  { lo, hi, }
}

///|
/// Construct a Euclidean rhythm spreading `pulses` across `steps`, rotated left
/// by `rotation`.
///
/// Requires `1 <= steps <= MAX_STEPS` and `0 <= pulses <= steps`.
/// `rotation` wraps modulo `steps` in left-rotation order.
pub fn Rhythm::euclid(
  pulses~ : Int32,
  steps~ : Int32,
  rotation~ : Int32 = 0,
) -> Rhythm raise RhythmError {
  guard steps > 0 else { raise NonPositiveSteps(steps) }
  guard steps <= MAX_STEPS else { raise StepsExceedLimit(steps) }
  guard pulses >= 0 else { raise NegativePulses(pulses) }
  guard pulses <= steps else { raise PulsesExceedSteps(pulses, steps) }
  let norm_rot = normalize_step(rotation, steps)
  let bits : Bits128 = if pulses == 0 {
    { lo: 0UL, hi: 0UL, }
  } else if pulses == steps {
    width_mask128(steps)
  } else {
    rotate_left128(bjorklund128(pulses, steps), steps, norm_rot)
  }
  { steps, lo: bits.lo, hi: bits.hi, }
}

///|
pub fn Rhythm::steps(self : Rhythm) -> Int32 {
  self.steps
}

///|
/// Number of active pulses in this rhythm.
pub fn Rhythm::pulses(self : Rhythm) -> Int32 {
  self.lo.popcnt() + self.hi.popcnt()
}

///|
/// True when no step triggers.
pub fn Rhythm::is_silent(self : Rhythm) -> Bool {
  self.lo == 0UL && self.hi == 0UL
}

///|
/// Canonical step-string representation (`'x'` for hits, `'.'` for rests,
/// length `self.steps()`). Uniquely identifies the rhythm independent of its
/// internal bit layout.
pub impl Show for Rhythm with fn output(self, logger) {
  for i in 0..<self.steps {
    logger.write_char(if self.hit(i) { 'x' } else { '.' })
  }
}

///|
/// O(1) cyclic hit test (wraps `step` modulo `self.steps()`).
/// Strictly zero-allocation on both native and WasmGC.
#alias("_[_]")
pub fn Rhythm::hit(self : Rhythm, step : Int32) -> Bool {
  let idx = normalize_step(step, self.steps)
  if idx < 64 {
    ((self.lo >> idx) & 1UL) != 0UL
  } else {
    ((self.hi >> (idx - 64)) & 1UL) != 0UL
  }
}

///|
/// O(1) cyclic hit test as if `self` were rotated left by `delta` steps,
/// without rotating the 128-bit mask or constructing a new `Rhythm`.
///
/// Strictly zero-allocation and overflow-safe on both native and WasmGC.
pub fn Rhythm::hit_rotated(self : Rhythm, step : Int32, delta : Int32) -> Bool {
  let s = normalize_step(step, self.steps)
  let d = normalize_step(delta, self.steps)
  let idx = (s + d) % self.steps
  if idx < 64 {
    ((self.lo >> idx) & 1UL) != 0UL
  } else {
    ((self.hi >> (idx - 64)) & 1UL) != 0UL
  }
}

///|
/// Rotate left by `delta` steps in O(1) using bit shifts.
pub fn Rhythm::rotated(self : Rhythm, delta : Int32) -> Rhythm {
  let step_delta = normalize_step(delta, self.steps)
  let bits = rotate_left128(
    { lo: self.lo, hi: self.hi, },
    self.steps,
    step_delta,
  )
  { steps: self.steps, lo: bits.lo, hi: bits.hi, }
}
