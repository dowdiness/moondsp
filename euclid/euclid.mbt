///|
/// Maximum step count representable in a 64-bit `EuclidMask`.
pub const MAX_STEPS : Int32 = 64

///|
/// Validation errors raised when constructing a `EuclidMask`.
#non_exhaustive
#derive(Eq, Debug)
pub(all) suberror EuclidError {
  NonPositiveSteps(Int32)
  StepsExceedLimit(Int32)
  NegativePulses(Int32)
}

///|
/// Fixed-width Euclidean rhythm bitmask for `0 <= pulses <= steps <= 64`.
///
/// Bit `i` (LSB-first) is `1` when step `i` triggers after left rotation.
///
/// Query methods (`hit`, `hit_rotated`) are O(1) and strictly zero-allocation
/// on both native and WasmGC. Value-returning builders (`EuclidMask(...)`,
/// `rotated`) are stack/register values on native; on WasmGC they may construct
/// a small GC struct when not inlined, so prefer `hit_rotated` for live
/// rotation on WasmGC hot paths.
///
/// ```mbt check
/// test {
///   let tresillo = @euclid.EuclidMask(pulses=3, steps=8)
///   inspect(tresillo.pulses, content="3")
///   inspect(tresillo.steps, content="8")
///   inspect(tresillo[0], content="true")
///   inspect(tresillo[1], content="false")
///   inspect(tresillo[3], content="true")
///   inspect(tresillo[6], content="true")
/// }
/// ```
#valtype
#derive(Eq, Debug)
pub struct EuclidMask {
  pulses : Int32
  steps : Int32
  rotation : Int32
  bits : UInt64
}

///|
fn width_mask(steps : Int32) -> UInt64 {
  if steps >= MAX_STEPS {
    0xFFFF_FFFF_FFFF_FFFFUL
  } else {
    (1UL << steps) - 1UL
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
///
/// In LSB-first bit order (bit 0 = step 0), left rotation (`step i` reads
/// `base[(i + r) % steps]`) shifts bits right by `r` and wraps the lowest `r`
/// bits into the highest `r` positions.
fn rotate_left_mask(bits : UInt64, steps : Int32, r : Int32) -> UInt64 {
  if r == 0 || bits == 0UL {
    return bits
  }
  ((bits >> r) | (bits << (steps - r))) & width_mask(steps)
}

///|
/// 6-scalar Bjorklund algorithm producing an LSB-first `UInt64` bitmask with
/// zero heap allocations. Requires `1 <= k < n <= 64`.
fn bjorklund_u64(k : Int32, n : Int32) -> UInt64 {
  let mut f_bits = 1UL
  let mut f_len = 1
  let mut f_cnt = k
  let mut b_bits = 0UL
  let mut b_len = 1
  let mut b_cnt = n - k
  while b_cnt > 1 {
    let pairs = if f_cnt < b_cnt { f_cnt } else { b_cnt }
    let merged_bits = f_bits | (b_bits << f_len)
    let merged_len = f_len + b_len
    if f_cnt > pairs {
      b_bits = f_bits
      b_len = f_len
      b_cnt = f_cnt - pairs
    } else {
      b_cnt = b_cnt - pairs
    }
    f_bits = merged_bits
    f_len = merged_len
    f_cnt = pairs
    if f_cnt <= 1 {
      break
    }
  }
  let mut bits = 0UL
  let mut pos = 0
  for _ in 0..<f_cnt {
    bits = bits | (f_bits << pos)
    pos += f_len
  }
  for _ in 0..<b_cnt {
    bits = bits | (b_bits << pos)
    pos += b_len
  }
  bits
}

///|
/// Construct a Euclidean rhythm bitmask.
///
/// - `pulses == 0` produces a silent mask (`bits == 0UL`).
/// - `pulses > steps` clamps `pulses` to `steps` (every step triggers) so live
///   step-count shrinking never fails.
/// - `rotation` wraps modulo `steps` in left-rotation order.
///
/// ```mbt check
/// test {
///   let m0 = @euclid.EuclidMask(pulses=2, steps=5, rotation=0)
///   inspect(m0.bits, content="5")
///   let m1 = @euclid.EuclidMask(pulses=2, steps=5, rotation=1)
///   inspect(m1.bits, content="18")
/// }
/// ```
pub fn EuclidMask::EuclidMask(
  pulses~ : Int32,
  steps~ : Int32,
  rotation~ : Int32 = 0,
) -> EuclidMask raise EuclidError {
  guard steps > 0 else { raise NonPositiveSteps(steps) }
  guard steps <= MAX_STEPS else { raise StepsExceedLimit(steps) }
  guard pulses >= 0 else { raise NegativePulses(pulses) }
  let clamped_pulses = if pulses > steps { steps } else { pulses }
  let norm_rot = normalize_rotation(rotation, steps)
  let bits = if clamped_pulses == 0 {
    0UL
  } else if clamped_pulses == steps {
    width_mask(steps)
  } else {
    rotate_left_mask(bjorklund_u64(clamped_pulses, steps), steps, norm_rot)
  }
  { pulses: clamped_pulses, steps, rotation: norm_rot, bits, }
}

///|
/// O(1) hit test (returns `false` for out-of-range step indices).
///
/// Strictly zero-allocation on both native and WasmGC.
///
/// ```mbt check
/// test {
///   let mask = @euclid.EuclidMask(pulses=3, steps=8)
///   inspect(mask.hit(0), content="true")
///   inspect(mask.hit(-1), content="false")
///   inspect(mask.hit(8), content="false")
/// }
/// ```
#alias("_[_]")
pub fn EuclidMask::hit(self : EuclidMask, step : Int32) -> Bool {
  step >= 0 && step < self.steps && ((self.bits >> step) & 1UL) != 0UL
}

///|
/// O(1) hit test as if `self` were rotated left by `delta` steps, without
/// constructing a new `EuclidMask`.
///
/// Strictly zero-allocation on both native and WasmGC. Returns `false` for
/// out-of-range `step` indices.
///
/// ```mbt check
/// test {
///   let base = @euclid.EuclidMask(pulses=2, steps=5)
///   inspect(base.hit_rotated(0, 1), content="false")
///   inspect(base.hit_rotated(1, 1), content="true")
///   inspect(base.hit_rotated(4, 1), content="true")
/// }
/// ```
pub fn EuclidMask::hit_rotated(
  self : EuclidMask,
  step : Int32,
  delta : Int32,
) -> Bool {
  guard step >= 0 && step < self.steps else { return false }
  let shift = normalize_rotation(delta, self.steps)
  let idx = (step + shift) % self.steps
  ((self.bits >> idx) & 1UL) != 0UL
}

///|
/// Rotate left by `delta` steps in O(1) using two bit shifts (no Bjorklund
/// recomputation).
///
/// ```mbt check
/// test {
///   let base = @euclid.EuclidMask(pulses=2, steps=5)
///   let shifted = base.rotated(1)
///   inspect(
///     shifted == @euclid.EuclidMask(pulses=2, steps=5, rotation=1),
///     content="true",
///   )
/// }
/// ```
pub fn EuclidMask::rotated(self : EuclidMask, delta : Int32) -> EuclidMask {
  let step_delta = normalize_rotation(delta, self.steps)
  let new_rot = (self.rotation + step_delta) % self.steps
  let new_bits = rotate_left_mask(self.bits, self.steps, step_delta)
  { pulses: self.pulses, steps: self.steps, rotation: new_rot, bits: new_bits, }
}
