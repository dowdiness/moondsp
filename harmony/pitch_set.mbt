///|
/// A 12-bit set of pitch classes (0..11). Value-typed with zero heap
/// allocations for membership, set operations, and transposition.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct PitchSet {
  priv bits : UInt32
}

///|
const CHROMATIC_MASK : UInt32 = 0xFFFU

///|
pub impl Default for PitchSet with fn default() -> PitchSet {
  { bits: 0U, }
}

///|
/// Build a `PitchSet` from pitch classes.
pub fn PitchSet::from(pcs : ArrayView[PitchClass]) -> PitchSet {
  let mut bits = 0U
  for pc in pcs {
    bits = bits | (1U << pc.semitone())
  }
  { bits, }
}

///|
pub fn PitchSet::contains(self : PitchSet, pc : PitchClass) -> Bool {
  (self.bits & (1U << pc.semitone())) != 0U
}

///|
pub fn PitchSet::is_empty(self : PitchSet) -> Bool {
  self.bits == 0U
}

///|
pub fn PitchSet::count(self : PitchSet) -> Int32 {
  self.bits.popcnt()
}

///|
pub fn PitchSet::insert(self : PitchSet, pc : PitchClass) -> PitchSet {
  { bits: self.bits | (1U << pc.semitone()), }
}

///|
pub fn PitchSet::remove(self : PitchSet, pc : PitchClass) -> PitchSet {
  { bits: self.bits & (1U << pc.semitone()).lnot(), }
}

///|
/// Set union (`|`).
pub impl BitOr for PitchSet with fn lor(self : PitchSet, other : PitchSet) -> PitchSet {
  { bits: self.bits | other.bits, }
}

///|
/// Set intersection (`&`).
pub impl BitAnd for PitchSet with fn land(self : PitchSet, other : PitchSet) -> PitchSet {
  { bits: self.bits & other.bits, }
}

///|
/// Transpose every pitch class in the set by `interval` (mod 12).
pub fn PitchSet::transpose(
  self : PitchSet,
  interval : @pitch.Interval,
) -> PitchSet {
  let shift = (interval.semitones() % 12 + 12) % 12
  if shift == 0 {
    return self
  }
  let rotated = ((self.bits << shift) | (self.bits >> (12 - shift))) &
    CHROMATIC_MASK
  { bits: rotated, }
}

///|
/// Iterate over the pitch classes in ascending semitone order (`0..11`).
pub fn PitchSet::iter(self : PitchSet) -> Iter[PitchClass] {
  let mut rem = self.bits
  Iter(fn() {
    if rem == 0U {
      None
    } else {
      let pc = rem.ctz()
      rem = rem & (rem - 1U)
      Some(PitchClass(pc))
    }
  })
}

///|
/// Return the pitch classes in ascending semitone order (`0..11`).
pub fn PitchSet::to_array(self : PitchSet) -> Array[PitchClass] {
  let out : Array[PitchClass] = Array(capacity=self.count())
  let mut rem = self.bits
  while rem != 0U {
    let pc = rem.ctz()
    out.push(PitchClass(pc))
    rem = rem & (rem - 1U)
  }
  out
}
