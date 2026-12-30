///|
fn standard_rate(hz : Int32) -> @meter.SampleRate raise RenderError {
  @meter.SampleRate(hz.to_double()) catch {
    _ => raise InvalidSampleRate(hz)
  }
}

///|
/// The context owns enough space for the standard bank at its actual rate.
/// No host files, running players or shared sample stores are consulted.
fn standard_context(
  sample_rate : @meter.SampleRate,
  block_size~ : Int32 = BLOCK,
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
  let generated = @presets.generated_frames(@presets.PING_SECONDS, hz) +
    @presets.generated_frames(@presets.BURST_SECONDS, hz)
  let capacity = @recordings.capacity(hz) + generated
  let store = @moondsp.SampleStore(
    max_entries=@palette.Catalog::standard().samples().length(),
    max_frames=FrameCount(capacity),
    capacity=ScalarCount(capacity),
  ) catch {
    error => raise Store(error)
  }
  @moondsp.DspContext(sample_rate=rate, block_size~, samples=store) catch {
    _ => raise InvalidBlockSize(block_size)
  }
}

///|
/// Problems with the bundled bank. FLAC and installation failures preserve
/// the public decoder and sample store errors as the load failure's cause.
pub suberror RecordingError {
  MissingRecording
  InvalidRecording(String)
  TooManyFrames(Int32)
}

///|
/// Called only for an absent waveform whose catalog entry was checked
/// by the player or the offline renderer before consulting the store.
fn load_sample(
  ctx : @moondsp.DspContext,
  sample : @palette.Sample,
) -> Unit raise {
  let store = ctx.samples
  let rate = ctx.sample_rate
  match sample.waveform {
    Generated(_) => @presets.load_generated(store, rate, samples=[sample])
    Recorded => {
      guard @recordings.file(sample.sound.name()) is Some(bytes) else {
        raise MissingRecording
      }
      let (pcm, layout) = @sample_assets.prepare_pcm(bytes, rate) catch {
        InvalidFlac(error) => raise error
        InvalidRecording(message) =>
          raise RecordingError::InvalidRecording(message)
        TooManyFrames(limit) => raise RecordingError::TooManyFrames(limit)
      }
      @presets.register_pcm(store, sample, pcm, layout~)
    }
  }
}
