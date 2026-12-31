///|
fn standard_rate(hz : Int32) -> @meter.SampleRate raise RenderError {
  @meter.SampleRate(hz.to_double()) catch {
    _ => raise InvalidSampleRate(hz)
  }
}

///|
fn standard_context(
  sample_rate : @meter.SampleRate,
  block_size : Int32,
) -> @moondsp.DspContext raise RenderError {
  ignore(
    @meter.BlockFrames(block_size) catch {
      _ => raise InvalidBlockSize(block_size)
    },
  )
  let hz = sample_rate.hz()
  let rate = @moondsp.SampleRate(hz) catch {
    _ => raise InvalidSampleRate(hz.to_int())
  }
  @moondsp.DspContext(
    sample_rate=rate,
    block_size~,
    samples=@player.sample_store(),
  ) catch {
    _ => raise InvalidBlockSize(block_size)
  }
}

///|
/// The waveform that comes with a sample.
fn load_sample(
  sample : @palette.Sample,
  rate : @moondsp.SampleRate,
) -> @moondsp.Pcm? raise {
  match sample.waveform {
    Generated(generator) => Some(@presets.generate(generator, rate))
    External => None
    File({ bytes, channels, }) => Some(@pcm.decode(bytes, rate, channels~))
    Bundled =>
      match @recordings.file(sample.sound.name()) {
        Some(bytes) => Some(@pcm.decode(bytes, rate))
        None => None
      }
  }
}
