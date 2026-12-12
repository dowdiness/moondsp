///|
/// Sapling's sample rate; its constructor raises, this one does not.
pub struct SampleRate {
  priv hz : Double
}

///|
pub fn SampleRate::of(hz : Double) -> SampleRate {
  { hz, }
}

///|
pub fn SampleRate::hz(self : SampleRate) -> Double {
  self.hz
}
