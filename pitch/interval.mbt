///|
/// A signed chromatic pitch interval measured in semitones.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct Interval {
  priv semitones : Int32
}

///|
pub fn Interval::Interval(semitones : Int32) -> Interval {
  { semitones, }
}

///|
pub fn Interval::semitones(self : Interval) -> Int32 {
  self.semitones
}

///|
pub fn Interval::octaves(octaves : Int32) -> Interval {
  { semitones: octaves * 12, }
}

///|
pub fn Interval::abs(self : Interval) -> Interval {
  { semitones: self.semitones.abs(), }
}

///|
pub impl Default for Interval with fn default() -> Interval {
  { semitones: 0, }
}

///|
pub impl Add for Interval with fn add(self : Interval, other : Interval) -> Interval {
  { semitones: self.semitones + other.semitones, }
}

///|
pub impl Sub for Interval with fn sub(self : Interval, other : Interval) -> Interval {
  { semitones: self.semitones - other.semitones, }
}

///|
pub impl Neg for Interval with fn neg(self : Interval) -> Interval {
  { semitones: -self.semitones, }
}
