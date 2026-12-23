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
  /// Not finite, negative, or longer than 2,147,483,647 samples at the sample rate.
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
  /// Not finite or not positive.
  InvalidSaturationDrive(Double)
  /// Outside -0.5 to 0.5.
  InvalidAsymmetry(Double)
  /// Not finite, outside (0, 1], or too small to advance Float phase.
  InvalidDecimationRatio(Double)
  /// Outside 1 to 24.
  InvalidBitDepth(Int32)
}

///|
pub impl Show for DspValueError with fn output(self, logger) {
  match self {
    InvalidSampleRate(hz) =>
      logger <+
        "sample rate \{hz} Hz is not finite, below 1 Hz, or out of range"
    InvalidBlockSize(frames) => logger <+ "block size \{frames} is negative"
    InvalidFrequency(hz) => logger <+ "frequency \{hz} Hz is not finite"
    InvalidSmoothingTime(seconds) =>
      logger <+
        "smoothing time \{seconds} s is not finite, negative, or too long for the sample rate"
    InvalidRatio(ratio) => logger <+ "ratio \{ratio} is not finite"
    InvalidStageTime(seconds) =>
      logger <+
        "stage time \{seconds} s is not finite, negative, or longer than 2147483647 samples"
    InvalidRampTime(seconds) =>
      logger <+
        "ramp time \{seconds} s is negative or longer than 2147483647 samples"
    InvalidSustainLevel(level) =>
      logger <+ "sustain level \{level} is outside 0 to 1"
    InvalidFeedbackAmount(amount) =>
      logger <+ "feedback amount \{amount} is outside the stable feedback range"
    InvalidDelaySamples(samples, capacity) =>
      logger <+
        "delay \{samples} samples does not fit a capacity of \{capacity} samples of at least 1"
    InvalidFractionalDelaySamples(samples, capacity) =>
      logger <+
        "fractional delay \{samples} samples is not finite or does not fit a capacity of \{capacity} samples of at least 1"
    InvalidCutoffFrequency(hz) =>
      logger <+ "cutoff frequency \{hz} Hz is not above 0 and below Nyquist"
    InvalidQFactor(q) =>
      logger <+
        "Q factor \{q} is not finite, not above 0, or has a reciprocal that is not finite"
    InvalidPanPosition(position) =>
      logger <+ "pan position \{position} is outside -1 to 1"
    InvalidDecayTime(seconds) =>
      logger <+ "decay time \{seconds} s is outside 0.2 to 20 s"
    InvalidDamping(damping) =>
      logger <+ "damping \{damping} is outside 0 to 0.95"
    InvalidSliceFraction(fraction) =>
      logger <+ "slice fraction \{fraction} is outside 0 to 1"
    InvalidSampleNumber(number) =>
      logger <+
        "sample number \{number} is not a whole number from 0 to 2147483647"
    InvalidPulseWidth(width) =>
      logger <+ "pulse width \{width} is outside 0.01 to 0.99"
    ChannelLengthMismatch(left, right) =>
      logger <+
        "stereo channel length mismatch: left has \{left} samples, right has \{right} samples"
    InvalidDelayTime(seconds) =>
      logger <+
        "delay time \{seconds} s is not finite, not positive, or exceeds capacity"
    InvalidDrive(drive) => logger <+ "drive \{drive} is outside 0 to 1"
    InvalidCompression(compression) =>
      logger <+ "compression \{compression} is outside 0 to 1"
    InvalidThresholdDb(db) =>
      logger <+ "threshold \{db} dB is outside -36 to 0 dB"
    InvalidCompressorRatio(ratio) =>
      logger <+ "compressor ratio \{ratio} is outside 1 to 20"
    InvalidMakeupGainDb(db) =>
      logger <+ "makeup gain \{db} dB is outside 0 to 12 dB"
    InvalidDynamicsTime(seconds) =>
      logger <+
        "dynamics time \{seconds} s is not finite, not positive, or exceeds range"
    InvalidSaturationDrive(drive) =>
      logger <+ "saturation drive \{drive} is not finite or not positive"
    InvalidAsymmetry(asymmetry) =>
      logger <+ "asymmetry \{asymmetry} is outside -0.5 to 0.5"
    InvalidDecimationRatio(ratio) =>
      logger <+
        "decimation ratio \{ratio} is not finite, outside (0, 1], or too small to advance Float phase"
    InvalidBitDepth(bits) => logger <+ "bit depth \{bits} is outside 1 to 24"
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
  guard is_finite(hz) && hz >= LOWEST_SAMPLE_RATE_HZ else {
    raise InvalidSampleRate(hz)
  }
  { hz, }
}

///|
/// The lowest rate `SampleRate` accepts.
const LOWEST_SAMPLE_RATE_HZ : Double = 1.0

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
