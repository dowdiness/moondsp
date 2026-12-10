///|
/// A value DSP code cannot run with, and the value given.
#derive(Debug)
pub suberror DspValueError {
  /// Not finite, below 1 Hz, or outside the supported range for the processor.
  InvalidSampleRate(Double)
  /// Negative.
  InvalidBlockSize(Int32)
  /// Not finite.
  InvalidFrequency(Double)
  /// Not finite, negative, or too long for the sample rate.
  InvalidSmoothingTime(Double)
  /// Not finite.
  InvalidRatio(Double)
  /// Not finite, or negative.
  InvalidStageTime(Double)
  /// Negative, or longer than 2,147,483,647 samples at the sample rate.
  InvalidRampTime(Double)
  /// Outside 0 to 1.
  InvalidSustainLevel(Double)
  /// Outside the stable feedback range.
  InvalidFeedbackAmount(Double)
  /// The delay, outside 0 to the capacity, or the capacity, below 1.
  InvalidDelaySamples(Int32, Int32)
  /// The fractional delay, non-finite or outside 0 to the capacity, or the capacity, below 1.
  InvalidFractionalDelaySamples(Double, Int32)
  /// Not above 0 and below the Nyquist frequency of the sample rate.
  InvalidCutoffFrequency(Double)
  /// Not finite, not above 0, or with a reciprocal that is not finite.
  InvalidQFactor(Double)
  /// Outside -1 to 1.
  InvalidPanPosition(Double)
  /// Outside 0.2 to 20 seconds.
  InvalidDecayTime(Double)
  /// Outside 0 to 0.95.
  InvalidDamping(Double)
  /// Outside 0 to 1.
  InvalidSliceFraction(Double)
  /// Not a whole number from 0 to 2,147,483,647.
  InvalidSampleNumber(Double)
  /// Outside 0.01 to 0.99.
  InvalidPulseWidth(Double)
  /// Left and right stereo channel buffers have different lengths.
  ChannelLengthMismatch(Int32, Int32)
  /// Not finite, not positive, or exceeds the supported delay capacity.
  InvalidDelayTime(Double)
  /// Outside 0 to 1.
  InvalidDrive(Double)
  /// Outside 0 to 1.
  InvalidCompression(Double)
  /// Outside -36 to 0 dB.
  InvalidThresholdDb(Double)
  /// Outside 1 to 20.
  InvalidCompressorRatio(Double)
  /// Outside 0 to 12 dB.
  InvalidMakeupGainDb(Double)
  /// Not finite, not positive, or exceeds the supported dynamics time range.
  InvalidDynamicsTime(Double)
}

///|
pub impl Show for DspValueError with fn output(self, logger) {
  match self {
    InvalidSampleRate(hz) =>
      logger.write_string(
        "sample rate \{hz} Hz is not finite, below 1 Hz, or out of range",
      )
    InvalidBlockSize(frames) =>
      logger.write_string("block size \{frames} is negative")
    InvalidFrequency(hz) =>
      logger.write_string("frequency \{hz} Hz is not finite")
    InvalidSmoothingTime(seconds) =>
      logger.write_string(
        "smoothing time \{seconds} s is not finite, negative, or too long for the sample rate",
      )
    InvalidRatio(ratio) => logger.write_string("ratio \{ratio} is not finite")
    InvalidStageTime(seconds) =>
      logger.write_string("stage time \{seconds} s is not finite or negative")
    InvalidRampTime(seconds) =>
      logger.write_string(
        "ramp time \{seconds} s is negative or longer than 2147483647 samples",
      )
    InvalidSustainLevel(level) =>
      logger.write_string("sustain level \{level} is outside 0 to 1")
    InvalidFeedbackAmount(amount) =>
      logger.write_string(
        "feedback amount \{amount} is outside the stable feedback range",
      )
    InvalidDelaySamples(samples, capacity) =>
      logger.write_string(
        "delay \{samples} samples does not fit a capacity of \{capacity} samples of at least 1",
      )
    InvalidFractionalDelaySamples(samples, capacity) =>
      logger.write_string(
        "fractional delay \{samples} samples is not finite or does not fit a capacity of \{capacity} samples of at least 1",
      )
    InvalidCutoffFrequency(hz) =>
      logger.write_string(
        "cutoff frequency \{hz} Hz is not above 0 and below Nyquist",
      )
    InvalidQFactor(q) =>
      logger.write_string(
        "Q factor \{q} is not finite, not above 0, or has a reciprocal that is not finite",
      )
    InvalidPanPosition(position) =>
      logger.write_string("pan position \{position} is outside -1 to 1")
    InvalidDecayTime(seconds) =>
      logger.write_string("decay time \{seconds} s is outside 0.2 to 20 s")
    InvalidDamping(damping) =>
      logger.write_string("damping \{damping} is outside 0 to 0.95")
    InvalidSliceFraction(fraction) =>
      logger.write_string("slice fraction \{fraction} is outside 0 to 1")
    InvalidSampleNumber(number) =>
      logger.write_string(
        "sample number \{number} is not a whole number from 0 to 2147483647",
      )
    InvalidPulseWidth(width) =>
      logger.write_string("pulse width \{width} is outside 0.01 to 0.99")
    ChannelLengthMismatch(left, right) =>
      logger.write_string(
        "stereo channel length mismatch: left has \{left} samples, right has \{right} samples",
      )
    InvalidDelayTime(seconds) =>
      logger.write_string(
        "delay time \{seconds} s is not finite, not positive, or exceeds capacity",
      )
    InvalidDrive(drive) =>
      logger.write_string("drive \{drive} is outside 0 to 1")
    InvalidCompression(compression) =>
      logger.write_string("compression \{compression} is outside 0 to 1")
    InvalidThresholdDb(db) =>
      logger.write_string("threshold \{db} dB is outside -36 to 0 dB")
    InvalidCompressorRatio(ratio) =>
      logger.write_string("compressor ratio \{ratio} is outside 1 to 20")
    InvalidMakeupGainDb(db) =>
      logger.write_string("makeup gain \{db} dB is outside 0 to 12 dB")
    InvalidDynamicsTime(seconds) =>
      logger.write_string(
        "dynamics time \{seconds} s is not finite, not positive, or exceeds range",
      )
  }
}

///|
/// A sample rate in Hz: finite and at least 1 Hz. Parse one with
/// `SampleRate(hz)` where the rate enters; code that has one needs no checks.
/// At least 1 Hz keeps `freq_hz / sample_rate` finite for any finite
/// frequency.
#valtype
#derive(Eq, Debug)
pub struct SampleRate {
  priv hz : Double
}

///|
pub fn SampleRate::SampleRate(hz : Double) -> SampleRate raise DspValueError {
  guard is_finite(hz) && hz >= 1.0 else { raise InvalidSampleRate(hz) }
  { hz, }
}

///|
/// The rate in Hz.
pub fn SampleRate::hz(self : SampleRate) -> Double {
  self.hz
}

///|
/// Shared execution context for block-based DSP processing.
pub struct DspContext {
  priv sample_rate : SampleRate
  priv block_size : Int32
  priv samples : SampleStore
}

///|
/// Create a DSP context. `block_size` must not be negative; 0 processes
/// nothing. Graphs compiled with it read recorded waveforms from `samples`,
/// which defaults to a store with no entries (ADR-0026 Decision 2).
pub fn DspContext::DspContext(
  sample_rate~ : SampleRate,
  block_size~ : Int32,
  samples~ : SampleStore = empty_sample_store,
) -> DspContext raise DspValueError {
  guard block_size >= 0 else { raise InvalidBlockSize(block_size) }
  { sample_rate, block_size, samples, }
}

///|
/// This context at every block size from 0 to its own, indexed by size, with
/// the same sample rate and store. For hosts that render shorter blocks.
pub fn DspContext::shorter_blocks(self : DspContext) -> FixedArray[DspContext] {
  FixedArray::makei(self.block_size + 1, block_size => { ..self, block_size, })
}

///|
/// The store graphs compiled with this context read waveforms from.
pub fn DspContext::samples(self : DspContext) -> SampleStore {
  self.samples
}

///|
/// Return the configured sample rate for this processing context.
pub fn DspContext::sample_rate(self : DspContext) -> SampleRate {
  self.sample_rate
}

///|
/// Return the configured block size for this processing context.
pub fn DspContext::block_size(self : DspContext) -> Int32 {
  self.block_size
}

///|
/// Create an owned audio buffer sized to this context's block size.
pub fn DspContext::make_buffer(
  self : DspContext,
  init~ : Float = 0.0,
) -> AudioBuffer {
  AudioBuffer::filled(self.block_size, init~)
}

///|
/// Create an owned stereo audio buffer sized to this context's block size.
pub fn DspContext::make_stereo_buffer(
  self : DspContext,
  init~ : Float = 0.0,
) -> StereoBuffer {
  StereoBuffer::filled(self.block_size, init~)
}
