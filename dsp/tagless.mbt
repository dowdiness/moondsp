///|
/// Core algebra for the Finally Tagless DSP representation.
/// Downstream packages implement this trait to provide different
/// interpretations (evaluation, code generation, pretty printing, etc.).
pub(open) trait ArithSym {
  fn constant(Double) -> Self
  fn mul(Self, Self) -> Self
  fn mix(Self, Self) -> Self
  fn clip(Self, Double) -> Self
}

///|
pub(open) trait DspSym: ArithSym {
  fn oscillator(Self, Waveform) -> Self
  fn noise(UInt32) -> Self
  /// `adsr(attack, decay, sustain, release)`, times in seconds.
  fn adsr(Double, Double, Double, Double) -> Self
  fn gain(Self, Double) -> Self
  fn output(Self) -> Self
}

///|
pub(open) trait FilterSym: DspSym {
  /// `filter(input, mode, cutoff_hz, q)`: the cutoff is a signal, as an
  /// oscillator's frequency is.
  fn filter(Self, FilterMode, Self, Double) -> Self
}

///|
pub(open) trait DelaySym: DspSym {
  /// `delay(input, max_delay, delay, feedback)`, times in seconds.
  fn delay(Self, Double, Double, Double) -> Self
}

///|
pub(open) trait StereoSym: DspSym {
  fn pan(Self, Double) -> Self
  fn stereo_mixdown(Self) -> Self
}
