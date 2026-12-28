///|
/// The sample peak that an export is scaled to, in dB below full scale.
pub struct PeakTarget {
  db : Double
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror PeakTargetOutOfRange {
  PeakTargetOutOfRange
}

///|
/// Below -90 dB, a peak is less than one step of a 16-bit sample.
pub fn PeakTarget::PeakTarget(
  db : Double,
) -> PeakTarget raise PeakTargetOutOfRange {
  guard db >= -90.0 && db <= 0.0 else { raise PeakTargetOutOfRange }
  { db, }
}

///|
/// The gain that gives the loudest sample the target.
pub fn PeakTarget::gain(
  self : PeakTarget,
  sound : Sound,
) -> Double raise RenderFailure {
  guard sound.peak > 0.0 && !sound.peak.is_inf() else {
    raise NoNormalizablePeak
  }
  @math.pow(10.0, self.db / 20.0) / sound.peak
}

///|
/// A WAV of 16-bit stereo, with every sample times `gain`. A sound that does not
/// fit is refused, since clipping would damage it.
pub fn Sound::encode_wav(
  self : Sound,
  gain~ : Double = 1.0,
) -> Bytes raise RenderFailure {
  let peak = self.peak * gain
  // A gain to 0 dB can round to just above it.
  guard peak <= 1.0 + 1.0e-9 else {
    raise AboveFullScale(amplitude_in_db(peak))
  }
  @wav.encode_from_float(
    format=PcmI16,
    sample_rate=RATE,
    channels=2,
    samples=self.samples,
    map_sample=sample => sample.to_double() * gain,
  ) catch {
    error => raise Unencodable(error)
  }
}
