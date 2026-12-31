///|
/// A waveform request failed before the renderer committed an onset.
/// The host's own error is preserved for callers that know its type.
#derive(Debug)
pub(all) suberror SampleError {
  Missing(@palette.Sample)
  /// The store cannot take the waveform.
  Refused(@palette.Sample, @moondsp.SampleRegistrationError)
  LoadFailed(@palette.Sample, Error)
}

///|
pub fn SampleError::sample(self : SampleError) -> @palette.Sample {
  match self {
    Missing(sample) | Refused(sample, _) | LoadFailed(sample, _) => sample
  }
}

///|
pub fn SampleError::message(self : SampleError) -> String {
  let name = self.sample().sound.name()
  match self {
    Missing(_) => "sample '\{name}' has no recording"
    Refused(_, error) => "cannot use sample '\{name}': it \{error}"
    LoadFailed(_, cause) => "cannot load sample '\{name}': \{cause}"
  }
}

///|
pub impl Show for SampleError with fn output(self, logger) {
  logger.write_string(self.message())
}
