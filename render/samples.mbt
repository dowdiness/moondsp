///|
fn standard_rate(hz : Int32) -> @transport.SampleRate raise RenderError {
  guard hz >= @sounds.MIN_SAMPLE_RATE else { raise InvalidSampleRate(hz) }
  @transport.SampleRate(hz.to_double()) catch {
    _ => raise InvalidSampleRate(hz)
  }
}

///|
/// The context owns enough space for the standard bank at its actual rate.
/// No host files, running players or shared sample stores are consulted.
fn standard_context(
  sample_rate : @transport.SampleRate,
  block_size~ : Int32 = BLOCK,
) -> @moondsp.DspContext raise RenderError {
  ignore(
    @transport.BlockFrames(block_size) catch {
      _ => raise InvalidBlockSize(block_size)
    },
  )
  let hz = sample_rate.hz()
  let rate = @moondsp.SampleRate(hz) catch {
    _ => raise InvalidSampleRate(hz.to_int())
  }
  let generated = (hz * @sample_bank.PING_SECONDS).round().to_int() +
    (hz * @sample_bank.BURST_SECONDS).round().to_int()
  let capacity = @recordings.capacity(hz) + generated
  let store = @moondsp.SampleStore(
    max_entries=@sound.Catalog::standard().samples().length(),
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
fn load_sample(ctx : @moondsp.DspContext, sample : @sound.Sound) -> Unit raise {
  let store = ctx.samples()
  let rate = ctx.sample_rate()
  guard sample.source is Sample(waveform~, ..) else {
    raise @sounds.NotASample(sample)
  }
  match waveform {
    Generated(_) => @sounds.load_generated(store, rate, samples=[sample])
    Recorded => {
      guard @recordings.file(sample.name()) is Some(bytes) else {
        raise MissingRecording
      }
      let (pcm, layout) = @sample_assets.prepare_pcm(bytes, rate) catch {
        InvalidFlac(error) => raise error
        InvalidRecording(message) =>
          raise RecordingError::InvalidRecording(message)
        TooManyFrames(limit) => raise RecordingError::TooManyFrames(limit)
      }
      @sounds.register_pcm(store, sample, pcm, layout~)
    }
  }
}
