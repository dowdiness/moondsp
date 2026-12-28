///|
/// The audio scheduler owns one compiled performance and its fixed scratch.
/// Its private construction key ties the pool layout to score compilation.
struct PatternScheduler {
  clock : @transport.Clock
  sample_rate : @transport.SampleRate
  block_frames : @transport.BlockFrames
  ctx : @moondsp.DspContext
  mix : Mixer
  mut signal_observer : ((Int64, Int64, Int64, Double, Double) -> Unit)?
  mut rejected_notes : Int32
  compiled : CompiledPlayback
}

///|
/// `takes_shape` says of each pool whether a score can give its notes a shape.
pub fn PatternScheduler::PatternScheduler(
  _key : @port.Key,
  tempo~ : @transport.Tempo,
  ctx~ : @moondsp.DspContext,
  pools~ : Array[@moondsp.VoicePool[@control.Control]],
  takes_shape~ : ReadOnlyArray[Bool],
) -> PatternScheduler raise SetupError {
  let (sample_rate, block_frames) = transport_format(ctx)
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let pools = pools.copy()
  {
    clock,
    sample_rate,
    block_frames,
    ctx,
    mix: Mixer(ctx, pools),
    compiled: CompiledPlayback(pools, takes_shape, clock, block_frames),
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
  let frames = output.length().min(self.ctx.block_size)
  mix.clear(output, reverb_send, delay_send)
  guard frames > 0 else { return Completed }
  if @read.current(self.compiled.run) is None &&
    self.compiled.carried == 0 &&
    self.active_note_count() == 0 &&
    !mix.has_followers() {
    let mut offset = 0
    while offset < frames {
      if mix.places.until_look() == 0 {
        mix.places.look()
      }
      let count = if mix.places.is_empty() {
        frames
      } else {
        mix.places.until_look().min(frames - offset)
      }
      mix.render_pools_slice(offset, count, output, reverb_send, delay_send)
      offset += count
    }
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

///|
pub fn PatternScheduler::active_note_count(self : PatternScheduler) -> Int32 {
  for slots in self.compiled.voices; total = 0 {
    let slot_count = for row in slots; n = 0 {
      continue if row.gated { n + 1 } else { n }
    } nobreak {
      n
    }
    continue total + slot_count
  } nobreak {
    total
  }
}

///|
/// Whether an effect still sounds, or something of the past is on its way in it.
pub fn PatternScheduler::places_sound(self : PatternScheduler) -> Bool {
  self.mix.places.may_sound()
}

///|
/// Notes refused at dispatch since the transport last reset, because an onset
/// value lies outside its domain or the sound routes to a pool this scheduler
/// does not play.
pub fn PatternScheduler::rejected_note_count(self : PatternScheduler) -> Int32 {
  self.rejected_notes
}
