///|
/// Signed semitone interval forming an Abelian group (Z, +, 0, -).
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Interval(Int32)

///|
pub fn Interval::fifth() -> Interval {
  Interval(7)
}

///|
pub fn Interval::octaves(n : Int32) -> Interval {
  Interval(n * 12)
}

///|
pub fn Interval::semitones(self : Interval) -> Int32 {
  self.0
}

///|
pub impl Default for Interval with fn default() {
  Interval(0)
}

///|
pub impl Add for Interval with fn add(self, other) {
  Interval(self.0 + other.0)
}

///|
pub impl Sub for Interval with fn sub(self, other) {
  Interval(self.0 - other.0)
}

///|
pub impl Neg for Interval with fn neg(self) {
  Interval(-self.0)
}

///|
pub impl Show for Interval with fn output(self, logger) {
  if self.0 >= 0 {
    logger.write_string("+")
  }
  Show::output(self.0, logger)
  logger.write_string("st")
}

///|
pub fn MidiNote::transpose(
  self : MidiNote,
  interval : Interval,
) -> MidiNote raise InvalidMidiNote {
  MidiNote(self.number() + interval.0)
}

///|
pub fn MidiNote::measure_to(self : MidiNote, other : MidiNote) -> Interval {
  Interval(other.number() - self.number())
}

///|
pub fn MidiNote::octave(self : MidiNote) -> Int32 {
  self.number() / 12 - 1
}
