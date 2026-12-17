///|
/// A waveform request failed before the renderer committed an onset.
/// The host's own error is preserved for callers that know its type.
#derive(Debug)
pub(all) suberror SampleError {
  ForeignCatalog(@sound.Sample)
  Missing(@sound.Sample)
  NotInstalled(@sound.Sample)
  LoadFailed(@sound.Sample, Error)
}

///|
pub fn SampleError::sample(self : SampleError) -> @sound.Sample {
  match self {
    ForeignCatalog(sample)
    | Missing(sample)
    | NotInstalled(sample)
    | LoadFailed(sample, _) => sample
  }
}

///|
pub fn SampleError::message(self : SampleError) -> String {
  let name = self.sample().name()
  match self {
    ForeignCatalog(_) => "sample '\{name}' does not belong to this catalog"
    Missing(_) => "load the waveform for '\{name}' before playback"
    NotInstalled(_) => "the loader did not install the waveform for '\{name}'"
    LoadFailed(_, cause) => "cannot load sample '\{name}': \{cause}"
  }
}

///|
pub impl Show for SampleError with fn output(self, logger) {
  logger.write_string(self.message())
}
