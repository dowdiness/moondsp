///|
/// The audio scheduler owns one compiled performance and its fixed scratch.
/// Its private construction key ties the pool layout to score compilation.
pub struct PatternScheduler {
  priv clock : @transport.Clock
  priv sample_rate : @transport.SampleRate
  priv block_frames : @transport.BlockFrames
  priv ctx : @moondsp.DspContext
  priv mix : Mixer
  priv mut signal_observer : ((Int64, @identity.SourceAtomId, Double, Double) -> Unit)?
  priv mut rejected_notes : Int32
  priv compiled : CompiledPlayback
}

///|
pub fn PatternScheduler::PatternScheduler(
  _key : @port.Key,
  tempo~ : @transport.Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : Array[@moondsp.VoicePool[@control.Control]],
  duck_trigger~ : Int32,
) -> PatternScheduler raise UnsupportedFormat {
  let sample_rate = @transport.SampleRate(ctx.sample_rate().hz()) catch {
    _ => raise UnsupportedSampleRate
  }
  let block_frames = @transport.BlockFrames(ctx.block_size()) catch {
    _ => raise UnsupportedBlockSize
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let pools = pools.copy()
  {
    clock,
    sample_rate,
    block_frames,
    ctx,
    mix: Mixer(ctx, pools, duck_trigger),
    compiled: CompiledPlayback(pools, clock, block_frames),
    signal_observer: None,
    rejected_notes: 0,
  }
}

///|
pub fn PatternScheduler::max_query_window(
  self : PatternScheduler,
) -> @pattern.QueryWindow {
  max_query_window_for(sample_rate=self.sample_rate, frames=self.block_frames)
}

///|
/// Render the output view, up to one block. A finished performance keeps rendering tails without
/// advancing the clock once no sounding voice needs a gate or signal.
pub fn PatternScheduler::process(
  self : PatternScheduler,
  output~ : @moondsp.MutStereoView,
  reverb_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
  delay_send~ : @moondsp.MutStereoView = @moondsp.MutStereoView::empty(),
) -> @transport.ClockStatus {
  let mix = self.mix
  let frames = output.length().min(self.ctx.block_size())
  mix.clear(output, reverb_send, delay_send)
  guard frames > 0 else { return Completed }
  if @read.current(self.compiled.run) is None &&
    self.compiled.carried == 0 &&
    self.active_note_count() == 0 &&
    !mix.pools.any(pool => pool.has_followers()) {
    mix.render_pools_slice(0, frames, output, reverb_send, delay_send)
  } else if self.render_compiled(frames, output, reverb_send, delay_send)
    is Exhausted {
    mix.clear(output, reverb_send, delay_send)
    mix.silence()
    self.compiled.reset()
    return Exhausted
  }
  mix.finish(frames, output, reverb_send, delay_send)
  Completed
}

///|
pub fn PatternScheduler::last_sanitized_count(self : PatternScheduler) -> Int32 {
  self.mix.last_sanitized_count
}
