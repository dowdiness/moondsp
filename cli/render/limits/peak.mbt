///|
/// A requested dBFS level and its nearest positive Float32 amplitude.
pub struct PeakTarget {
  priv requested_dbfs : Double
  priv amplitude : Float
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror PeakTargetOutOfRange {
  PeakTargetOutOfRange
}

///|
pub fn PeakTargetOutOfRange::message(_ : PeakTargetOutOfRange) -> String {
  "expected a finite dBFS target at most 0 with a nonzero Float32 peak"
}

///|
pub fn PeakTarget::PeakTarget(
  requested_dbfs : Double,
) -> PeakTarget raise PeakTargetOutOfRange {
  guard requested_dbfs <= 0.0 && !requested_dbfs.is_inf() else {
    raise PeakTargetOutOfRange
  }
  let amplitude = Float::from_double(@math.pow(10.0, requested_dbfs / 20.0))
  guard amplitude > 0.0 else { raise PeakTargetOutOfRange }
  { requested_dbfs, amplitude, }
}

///|
pub fn PeakTarget::dbfs(self : PeakTarget) -> Double {
  self.requested_dbfs
}

///|
pub fn PeakTarget::amplitude(self : PeakTarget) -> Float {
  self.amplitude
}
