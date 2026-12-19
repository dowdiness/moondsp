///|
/// Maximum step count representable in a 128-bit `Rhythm`.
pub const MAX_STEPS : Int32 = 128

///|
/// Validation errors raised when constructing or combining `Rhythm` values.
#derive(Eq, Debug)
pub(all) suberror RhythmError {
  NonPositiveSteps(Int32)
  StepsExceedLimit(Int32)
  NegativePulses(Int32)
  MismatchedLength(Int32, Int32)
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
/// Query methods (`hit`, `hit_rotated`, `steps`, `pulses`) are O(1) and
/// strictly zero-allocation on both native and WasmGC.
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
fn normalize_rotation(rotation : Int32, steps : Int32) -> Int32 {
  let r = rotation % steps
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
fn validate_steps(steps : Int32) -> Unit raise RhythmError {
  guard steps > 0 else { raise NonPositiveSteps(steps) }
  guard steps <= MAX_STEPS else { raise StepsExceedLimit(steps) }
}

///|
/// Construct a Euclidean rhythm spreading `pulses` across `steps`, rotated left
/// by `rotation`.
///
/// - `pulses == 0` produces a silent rhythm.
/// - `pulses > steps` clamps to `steps` (every step triggers) so live
///   step-count shrinking never fails.
/// - `rotation` wraps modulo `steps` in left-rotation order.
pub fn Rhythm::euclid(
  pulses~ : Int32,
  steps~ : Int32,
  rotation~ : Int32 = 0,
) -> Rhythm raise RhythmError {
  validate_steps(steps)
  guard pulses >= 0 else { raise NegativePulses(pulses) }
  let clamped = if pulses > steps { steps } else { pulses }
  let norm_rot = normalize_rotation(rotation, steps)
  let bits : Bits128 = if clamped == 0 {
    { lo: 0UL, hi: 0UL, }
  } else if clamped == steps {
    width_mask128(steps)
  } else {
    rotate_left128(bjorklund128(clamped, steps), steps, norm_rot)
  }
  { steps, lo: bits.lo, hi: bits.hi, }
}

///|
/// A silent rhythm of `steps` length (zero pulses).
pub fn Rhythm::silent(steps : Int32) -> Rhythm raise RhythmError {
  validate_steps(steps)
  { steps, lo: 0UL, hi: 0UL, }
}

///|
/// A dense rhythm of `steps` length where every step triggers.
pub fn Rhythm::every(steps : Int32) -> Rhythm raise RhythmError {
  validate_steps(steps)
  let bits = width_mask128(steps)
  { steps, lo: bits.lo, hi: bits.hi, }
}

///|
/// Construct a rhythm from raw LSB-first bitmasks, masked to `steps`.
pub fn Rhythm::from_bits(
  steps~ : Int32,
  lo : UInt64,
  hi~ : UInt64 = 0UL,
) -> Rhythm raise RhythmError {
  validate_steps(steps)
  let mask = width_mask128(steps)
  { steps, lo: lo & mask.lo, hi: hi & mask.hi, }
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
/// O(1) hit test (returns `false` for out-of-range step indices).
/// Strictly zero-allocation on both native and WasmGC.
#alias("_[_]")
pub fn Rhythm::hit(self : Rhythm, step : Int32) -> Bool {
  guard step >= 0 && step < self.steps else { return false }
  if step < 64 {
    ((self.lo >> step) & 1UL) != 0UL
  } else {
    ((self.hi >> (step - 64)) & 1UL) != 0UL
  }
}

///|
/// O(1) hit test as if `self` were rotated left by `delta` steps, without
/// constructing a new `Rhythm`.
///
/// Strictly zero-allocation on both native and WasmGC. Returns `false` for
/// out-of-range `step` indices.
pub fn Rhythm::hit_rotated(self : Rhythm, step : Int32, delta : Int32) -> Bool {
  guard step >= 0 && step < self.steps else { return false }
  let shift = normalize_rotation(delta, self.steps)
  let idx = (step + shift) % self.steps
  if idx < 64 {
    ((self.lo >> idx) & 1UL) != 0UL
  } else {
    ((self.hi >> (idx - 64)) & 1UL) != 0UL
  }
}

///|
/// Rotate left by `delta` steps in O(1) using bit shifts.
pub fn Rhythm::rotated(self : Rhythm, delta : Int32) -> Rhythm {
  let step_delta = normalize_rotation(delta, self.steps)
  let bits = rotate_left128(
    { lo: self.lo, hi: self.hi, },
    self.steps,
    step_delta,
  )
  { steps: self.steps, lo: bits.lo, hi: bits.hi, }
}

///|
/// Complement of this rhythm within its step length (hits become rests and vice
/// versa).
pub fn Rhythm::invert(self : Rhythm) -> Rhythm {
  let mask = width_mask128(self.steps)
  {
    steps: self.steps,
    lo: self.lo.lnot() & mask.lo,
    hi: self.hi.lnot() & mask.hi,
  }
}

///|
/// Layer two equal-length rhythms (a step triggers if either triggers).
pub fn Rhythm::union(self : Rhythm, other : Rhythm) -> Rhythm raise RhythmError {
  guard self.steps == other.steps else {
    raise MismatchedLength(self.steps, other.steps)
  }
  { steps: self.steps, lo: self.lo | other.lo, hi: self.hi | other.hi, }
}

///|
/// Mask two equal-length rhythms (a step triggers only if both trigger).
pub fn Rhythm::intersect(
  self : Rhythm,
  other : Rhythm,
) -> Rhythm raise RhythmError {
  guard self.steps == other.steps else {
    raise MismatchedLength(self.steps, other.steps)
  }
  { steps: self.steps, lo: self.lo & other.lo, hi: self.hi & other.hi, }
}

///|
/// Materialize the hit pattern as a `Bool` array of length `self.steps()`.
pub fn Rhythm::onsets(self : Rhythm) -> Array[Bool] {
  Array::makei(self.steps, i => self.hit(i))
}
