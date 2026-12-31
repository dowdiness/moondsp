///|
/// What becomes of the channels of a stereo recording.
pub(all) enum ChannelPolicy {
  /// Their mean.
  Mono
  Preserve
}

///|
#derive(Debug)
pub suberror DecodeError {
  InvalidFlac(@flac.FlacError)
  InvalidRecording(String)
  TooManyFrames(Int32)
}

///|
pub impl Show for DecodeError with fn output(self, logger) {
  match self {
    InvalidFlac(error) => logger <+ "invalid FLAC: \{Repr(error)}"
    InvalidRecording(reason) => logger.write_string(reason)
    TooManyFrames(limit) =>
      logger <+ "recording exceeds \{limit} frames after conversion"
  }
}

///|
const MAX_RECORDING_BYTES = 33_554_432

///|
const MAX_RECORDING_SAMPLES = 8_388_608

///|
/// Offline only. Fresh, interleaved PCM for registration or worker transfer.
/// Safety ceilings: 32 MiB encoded, 8 Mi scalars each decoded and converted.
/// The host's frame limit applies to the rounded destination timeline only.
pub fn decode(
  bytes : Bytes,
  rate : @dsp.SampleRate,
  channels~ : ChannelPolicy = Preserve,
  max_frames? : @dsp.FrameCount,
) -> (FixedArray[Float], @dsp.PcmLayout) raise DecodeError {
  guard bytes.length() <= MAX_RECORDING_BYTES else {
    raise InvalidRecording("recording exceeds 32 MiB")
  }
  let budget = MAX_RECORDING_SAMPLES.to_int64()
  let (samples, source_channels, hz) = match bytes[:] {
    [.. b"fLaC", ..] => {
      let file = @flac.decode_with_limit(bytes, budget, max_channels=2) catch {
        error => raise InvalidFlac(error)
      }
      (file.samples, file.channels, file.sample_rate)
    }
    _ => {
      let file = @wav.decode_with_limit(bytes, budget, max_channels=2) catch {
        NotRiff | NotWave => raise InvalidRecording("expected WAV or FLAC")
        InvalidFormat(reason) =>
          raise InvalidRecording("invalid WAV: \{reason}")
        Truncated(reason) => raise InvalidRecording("truncated WAV: \{reason}")
        UnsupportedFormat(tag~, bits~) =>
          raise InvalidRecording("unsupported WAV format \{tag}, \{bits} bits")
        NonFiniteSample(index~) =>
          raise InvalidRecording("non-finite WAV sample at \{index}")
        DataTooLarge =>
          raise InvalidRecording("WAV exceeds \{budget} decoded samples")
      }
      (file.samples, file.channels, file.sample_rate)
    }
  }
  let frames = samples.length() / source_channels
  guard frames > 0 else { raise InvalidRecording("empty recording") }
  let layout : @dsp.PcmLayout = match channels {
    Preserve if source_channels == 2 => Stereo
    _ => Mono
  }
  let width = layout.width()
  let ratio = rate.hz / hz.to_double()
  let size = (frames.to_double() * ratio).round().max(1.0)
  guard size <= (MAX_RECORDING_SAMPLES / width).to_double() else {
    raise InvalidRecording(
      "resampled recording exceeds \{MAX_RECORDING_SAMPLES} channel values",
    )
  }
  if max_frames is Some(limit) && size > limit.0.to_double() {
    raise TooManyFrames(limit.0)
  }
  let input = FixedArray::makei(frames * width, i => {
    let value = if source_channels == width {
      samples[i]
    } else {
      samples[2 * i] * 0.5 + samples[2 * i + 1] * 0.5
    }
    finite_float(value)
  })
  let pcm = if ratio == 1.0 {
    input
  } else {
    resample(input, width, ratio, size.to_int())
  }
  (pcm, layout)
}

///|
fn finite_float(value : Double) -> Float raise DecodeError {
  let x = Float::from_double(value)
  guard !x.is_inf() && !x.is_nan() else {
    raise InvalidRecording("recording contains a non-finite Float sample")
  }
  x
}

///|
const RADIUS = 32

///|
const PHASES = 256

///|
/// Blackman-windowed sinc, with its transition band below the lower Nyquist
/// frequency. Stretch the support in source frames when decimating. Tabulate
/// one symmetric half with linear interpolation, independent of rate ratio.
fn resample(
  input : FixedArray[Float],
  width : Int32,
  ratio : Double,
  length : Int32,
) -> FixedArray[Float] raise DecodeError {
  let table = FixedArray::makei(RADIUS * PHASES + 1, i => {
    let x = @math.PI * i.to_double() / PHASES.to_double()
    let w = x / RADIUS.to_double()
    let window = 0.42 + 0.5 * @math.cos(w) + 0.08 * @math.cos(2.0 * w)
    if i == 0 {
      0.92
    } else {
      window * @math.sin(x * 0.92) / x
    }
  })
  let scale = ratio.min(1.0)
  let radius = RADIUS.to_double() / scale
  let step = scale * PHASES.to_double()
  let frames = (input.length() / width).to_double()
  let output = FixedArray::make(length * width, 0.0F)
  for i in 0..<length {
    let center = i.to_double() / ratio
    let first = (center - radius).max(0.0).ceil().to_int()
    let end = (center + radius).min(frames).ceil().to_int()
    let mut left = 0.0
    let mut right = 0.0
    let mut gain = 0.0
    for j in first..<end {
      let x = (j.to_double() - center).abs() * step
      let k = x.to_int()
      if k < RADIUS * PHASES {
        let weight = table[k] + (x - k.to_double()) * (table[k + 1] - table[k])
        left += input[j * width].to_double() * weight
        if width == 2 {
          right += input[j * width + 1].to_double() * weight
        }
        gain += weight
      }
    }
    // Preserve DC even where the filter overlaps an edge of the recording.
    output[i * width] = finite_float(left / gain)
    if width == 2 {
      output[i * width + 1] = finite_float(right / gain)
    }
  }
  output
}
