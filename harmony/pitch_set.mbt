///|
/// A 12-bit set of pitch classes (0..11). Value-typed with zero heap
/// allocations for membership, set algebra, transposition, and inversion.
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
/// All twelve chromatic pitch classes.
pub fn PitchSet::chromatic() -> PitchSet {
  { bits: CHROMATIC_MASK, }
}

///|
/// A set containing only `pc`.
pub fn PitchSet::singleton(pc : PitchClass) -> PitchSet {
  { bits: 1U << pc.semitone(), }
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
/// Symmetric difference (`^`).
pub impl BitXOr for PitchSet with fn lxor(self : PitchSet, other : PitchSet) -> PitchSet {
  { bits: self.bits ^ other.bits, }
}

///|
/// Elements in `self` that are not in `other`.
pub fn PitchSet::difference(self : PitchSet, other : PitchSet) -> PitchSet {
  { bits: self.bits & other.bits.lnot(), }
}

///|
/// All chromatic pitch classes not in `self`.
pub fn PitchSet::complement(self : PitchSet) -> PitchSet {
  { bits: self.bits.lnot() & CHROMATIC_MASK, }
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
/// Invert every pitch class around `axis`: `pc -> 2 * axis - pc (mod 12)`.
pub fn PitchSet::invert(
  self : PitchSet,
  axis~ : PitchClass = PitchClass(0),
) -> PitchSet {
  let two_axis = axis.semitone() * 2 % 12
  let mut rem = self.bits
  let mut out = 0U
  while rem != 0U {
    let pc = rem.ctz()
    let inv = (two_axis - pc + 12) % 12
    out = out | (1U << inv)
    rem = rem & (rem - 1U)
  }
  { bits: out, }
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
