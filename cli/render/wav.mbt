///|
priv struct PeakNormalization {
  target : @limits.PeakTarget
  gain : Double
  encoded_peak : Float
}

///|
/// Encoded WAV data and the normalization result, if requested.
pub struct EncodedWav {
  bytes : Bytes
  priv normalization : PeakNormalization?
}

///|
/// The destination and normalization details to include in a render report.
pub struct WavExportReport {
  priv destination : String
  priv normalization : PeakNormalization?
}

///|
/// Build the report for an export destination without writing any bytes.
pub fn EncodedWav::report_for(
  self : EncodedWav,
  destination : String,
) -> WavExportReport {
  { destination, normalization: self.normalization, }
}

///|
fn PeakNormalization::PeakNormalization(
  target : @limits.PeakTarget,
  source_peak : Double,
) -> PeakNormalization raise RenderFailure {
  guard source_peak > 0.0 && !source_peak.is_inf() else {
    raise NoNormalizablePeak
  }
  let gain = target.amplitude().to_double() / source_peak
  // The absolute input peak occurs at a sample. Scaling and Float32 rounding
  // are monotone, so that sample still gives the written absolute peak.
  let encoded_peak = Float::from_double(source_peak * gain)
  { target, gain, encoded_peak, }
}

///|
/// Encode Float32 stereo WAV, optionally scaling both channels and the tail
/// by one gain. The render's samples and statistics are unchanged.
pub fn Rendering::encode_wav(
  self : Rendering,
  target_peak? : @limits.PeakTarget,
) -> EncodedWav raise RenderFailure {
  encode_stereo_wav(self.samples, self.stats.level.peak, target_peak)
}

///|
fn encode_stereo_wav(
  samples : ArrayView[Float],
  source_peak : Double,
  target_peak : @limits.PeakTarget?,
) -> EncodedWav raise RenderFailure {
  let normalization = target_peak.map(target => {
    PeakNormalization(target, source_peak)
  })
  let map_sample = normalization.map(applied => {
    let gain = applied.gain
    (sample : Float) => sample.to_double() * gain
  })
  let bytes = @wav.encode_from_float(
    format=IeeeF32,
    sample_rate=RATE,
    channels=2,
    samples~,
    map_sample?,
  ) catch {
    error => raise Unencodable(error)
  }
  { bytes, normalization, }
}
