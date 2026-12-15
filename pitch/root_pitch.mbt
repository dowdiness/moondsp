///|
/// A validated fractional MIDI root pitch in `[0.0, 127.0]`.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct RootPitch {
  priv midi : Double
}

///|
#derive(Eq, Debug)
pub(all) suberror InvalidRootPitch {
  InvalidRootPitch(Double)
}

///|
/// Whether `midi` is a finite fractional MIDI root pitch in `[0.0, 127.0]`.
pub fn RootPitch::is_valid(midi : Double) -> Bool {
  midi >= 0.0 && midi <= 127.0
}

///|
pub fn RootPitch::RootPitch(midi : Double) -> RootPitch raise InvalidRootPitch {
  guard RootPitch::is_valid(midi) else { raise InvalidRootPitch(midi) }
  { midi: midi + 0.0, }
}

///|
pub fn RootPitch::assume_valid(midi : Double) -> RootPitch {
  guard RootPitch::is_valid(midi) else { abort("not a valid root pitch") }
  { midi: midi + 0.0, }
}

///|
pub fn RootPitch::midi(self : RootPitch) -> Double {
  self.midi
}
