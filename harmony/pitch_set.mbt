///|
pub fn PitchClass::c() -> PitchClass {
  PitchClass(0)
}

///|
pub fn PitchClass::cs() -> PitchClass {
  PitchClass(1)
}

///|
pub fn PitchClass::d() -> PitchClass {
  PitchClass(2)
}

///|
pub fn PitchClass::eb() -> PitchClass {
  PitchClass(3)
}

///|
pub fn PitchClass::e() -> PitchClass {
  PitchClass(4)
}

///|
pub fn PitchClass::f() -> PitchClass {
  PitchClass(5)
}

///|
pub fn PitchClass::fs() -> PitchClass {
  PitchClass(6)
}

///|
pub fn PitchClass::g() -> PitchClass {
  PitchClass(7)
}

///|
pub fn PitchClass::ab() -> PitchClass {
  PitchClass(8)
}

///|
pub fn PitchClass::a() -> PitchClass {
  PitchClass(9)
}

///|
pub fn PitchClass::bb() -> PitchClass {
  PitchClass(10)
}

///|
pub fn PitchClass::b() -> PitchClass {
  PitchClass(11)
}

///|
/// Construct a validated MIDI note from this pitch class and octave (e.g. PitchClass::d().oct(4) == D4).
pub fn PitchClass::oct(
  self : PitchClass,
  octave : Int32,
) -> @pitch.MidiNote raise @pitch.InvalidMidiNote {
  @pitch.MidiNote((octave + 1) * 12 + self.semitone())
}

///|
pub impl Show for PitchClass with fn output(self, logger) {
  let name = match self.semitone() {
    0 => "C"
    1 => "C#"
    2 => "D"
    3 => "Eb"
    4 => "E"
    5 => "F"
    6 => "F#"
    7 => "G"
    8 => "Ab"
    9 => "A"
    10 => "Bb"
    _ => "B"
  }
  logger.write_string(name)
}

///|
/// 12-bit unboxed pitch-class set forming a complete Boolean algebra on P(Z_12)
/// with D_12 (transpose + invert) symmetry.
/// Read-only outside `harmony`: upper 20 bits are guaranteed 0 by construction.
#derive(Eq, Hash, Debug)
pub struct PitchSet(UInt32)

///|
pub fn PitchSet::from_bits(bits : UInt32) -> PitchSet {
  PitchSet(bits & 0xFFFU)
}

///|
pub fn PitchSet::from(pcs : ArrayView[PitchClass]) -> PitchSet {
  let mut mask = 0U
  for i in 0..<pcs.length() {
    mask = mask | (1U << pcs[i].semitone())
  }
  PitchSet(mask)
}

///|
pub fn PitchSet::of(pc : PitchClass) -> PitchSet {
  PitchSet(1U << pc.semitone())
}

///|
pub fn PitchSet::chromatic() -> PitchSet {
  PitchSet(0xFFFU)
}

///|
pub fn PitchSet::bits(self : PitchSet) -> UInt32 {
  self.0
}

///|
pub fn PitchSet::contains(self : PitchSet, pc : PitchClass) -> Bool {
  (self.0 & (1U << pc.semitone())) != 0U
}

///|
pub fn PitchSet::size(self : PitchSet) -> Int32 {
  self.0.popcnt()
}

///|
pub fn PitchSet::transpose(
  self : PitchSet,
  interval : @pitch.Interval,
) -> PitchSet {
  let k = (interval.semitones() % 12 + 12) % 12
  if k == 0 {
    return self
  }
  let m = self.0
  PitchSet(((m << k) | (m >> (12 - k))) & 0xFFFU)
}

///|
pub fn PitchSet::invert(
  self : PitchSet,
  axis~ : PitchClass = PitchClass::c(),
) -> PitchSet {
  let a2 = axis.semitone() * 2
  let mut rem = self.0
  let mut out = 0U
  while rem != 0U {
    let pc = rem.ctz()
    let inv = ((a2 - pc) % 12 + 12) % 12
    out = out | (1U << inv)
    rem = rem & (rem - 1U)
  }
  PitchSet(out)
}

///|
pub fn PitchSet::iter(self : PitchSet) -> Iter[PitchClass] {
  let mut rem = self.0
  Iter(
    fn() {
      if rem == 0U {
        None
      } else {
        let pc = rem.ctz()
        rem = rem & (rem - 1U)
        Some(PitchClass(pc))
      }
    },
    size_hint=self.size(),
  )
}

///|
pub impl Default for PitchSet with fn default() {
  PitchSet(0U)
}

///|
pub impl BitOr for PitchSet with fn lor(self, other) {
  PitchSet(self.0 | other.0)
}

///|
pub impl BitAnd for PitchSet with fn land(self, other) {
  PitchSet(self.0 & other.0)
}

///|
pub impl BitXOr for PitchSet with fn lxor(self, other) {
  PitchSet(self.0 ^ other.0)
}

///|
pub impl Show for PitchSet with fn output(self, logger) {
  logger.write_string("{")
  let mut rem = self.0
  let mut first = true
  while rem != 0U {
    if !first {
      logger.write_string(", ")
    }
    first = false
    let pc = rem.ctz()
    Show::output(PitchClass(pc), logger)
    rem = rem & (rem - 1U)
  }
  logger.write_string("}")
}

///|
/// Convert a Chord into its 12-bit unboxed PitchSet.
pub fn Chord::pitch_set(self : Chord) -> PitchSet {
  PitchSet::from(self.pitch_classes())
}
