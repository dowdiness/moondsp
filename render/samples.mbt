///|
fn standard_rate(hz : Int32) -> @meter.SampleRate raise RenderError {
  @meter.SampleRate(hz.to_double()) catch {
    _ => raise InvalidSampleRate(hz)
  }
}

///|
/// Its store has the samples that the scores of its player play, and grows with them.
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
  let store = @moondsp.SampleStore(
    max_entries=@palette.SAMPLE_ENTRIES,
    max_frames=FrameCount(@int.MAX_VALUE),
    capacity=ScalarCount(0),
  ) catch {
    _ => abort("a store without memory is valid")
  }
  @moondsp.DspContext(sample_rate=rate, block_size~, samples=store) catch {
    _ => raise InvalidBlockSize(block_size)
  }
}

///|
/// No file was supplied for this sample.
pub suberror MissingRecording {
  MissingRecording
}

///|
pub impl Show for MissingRecording with fn output(_, logger) {
  logger <+ "no recording was supplied"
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
  let (pcm, layout) = match sample.waveform {
    Generated(generator) =>
      (@presets.generate(generator, rate), @moondsp.PcmLayout::Mono)
    External => raise MissingRecording
    File({ bytes, channels, }) => @pcm.decode(bytes, rate, channels~)
    Bundled => {
      guard @recordings.file(sample.sound.name()) is Some(bytes) else {
        raise MissingRecording
      }
      @pcm.decode(bytes, rate)
    }
  }
  store.make_room(ScalarCount(pcm.length()))
  @presets.register_pcm(store, sample, pcm, layout~)
}
