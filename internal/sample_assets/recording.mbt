///|
#derive(Debug)
pub suberror RecordingError {
  InvalidFlac(@flac.FlacError)
  InvalidRecording(String)
}

///|
pub impl Show for RecordingError with fn output(self, logger) {
  match self {
    InvalidFlac(error) => logger.write_string("invalid FLAC: \{Repr(error)}")
    InvalidRecording(reason) => logger.write_string(reason)
  }
}

///|
const MAX_RECORDING_BYTES = 33_554_432

///|
const MAX_RECORDING_SAMPLES = 8_388_608

///|
/// Offline only. Decode mono or stereo WAV/FLAC, average stereo, and convert
/// to `rate` without changing the gain. Limits: 32 MiB encoded, 8 Mi samples
/// interleaved on input and 8 Mi frames of mono output.
pub fn prepare_recording(
  bytes : Bytes,
  rate : @moondsp.SampleRate,
) -> @sounds.Recording raise RecordingError {
  guard bytes.length() <= MAX_RECORDING_BYTES else {
    raise InvalidRecording("recording exceeds 32 MiB")
  }
  let budget = MAX_RECORDING_SAMPLES.to_int64()
  let (samples, channels, hz) = match bytes[:] {
    [.. b"fLaC", ..] => {
      let file = @flac.decode_with_limit(bytes, budget, max_channels=2) catch {
        error => raise InvalidFlac(error)
      }
      (file.samples(), file.channels(), file.sample_rate())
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
      (file.samples(), file.channels(), file.sample_rate())
    }
  }
  let frames = samples.length() / channels
  guard frames > 0 else { raise InvalidRecording("empty recording") }
  let ratio = rate.hz() / hz.to_double()
  let size = (frames.to_double() * ratio).round().max(1.0)
  guard size <= MAX_RECORDING_SAMPLES.to_double() else {
    raise InvalidRecording(
      "resampled recording exceeds \{MAX_RECORDING_SAMPLES} frames",
    )
  }
  let mono = FixedArray::makei(frames, i => {
    let value = if channels == 1 {
      samples[i]
    } else {
      samples[2 * i] * 0.5 + samples[2 * i + 1] * 0.5
    }
    finite_float(value)
  })
  let pcm = if ratio == 1.0 {
    mono
  } else {
    resample(mono, ratio, size.to_int())
  }
  @sounds.Recording::from_mono(pcm, rate)
}

///|
fn finite_float(value : Double) -> Float raise RecordingError {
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
  mono : FixedArray[Float],
  ratio : Double,
  length : Int32,
) -> FixedArray[Float] raise RecordingError {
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
  FixedArray::makei(length, i => {
    let center = i.to_double() / ratio
    let first = (center - radius).max(0.0).ceil().to_int()
    let end = (center + radius).min(mono.length().to_double()).ceil().to_int()
    let mut sum = 0.0
    let mut gain = 0.0
    for j in first..<end {
      let x = (j.to_double() - center).abs() * step
      let k = x.to_int()
      if k < RADIUS * PHASES {
        let weight = table[k] + (x - k.to_double()) * (table[k + 1] - table[k])
        sum += mono[j].to_double() * weight
        gain += weight
      }
    }
    // Preserve DC even where the filter overlaps an edge of the recording.
    finite_float(sum / gain)
  })
}
