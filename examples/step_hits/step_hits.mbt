///|
struct Hit {
  step : @dsp.PhaseStep
  decay : @dsp.StageTime
}

///|
pub fn Hit::Hit(
  pitch_hz : Double,
  decay_seconds~ : Double,
  sample_rate~ : @dsp.SampleRate,
) -> Hit raise @dsp.DspValueError {
  {
    step: @dsp.PhaseStep::from_hz(pitch_hz, sample_rate),
    decay: @dsp.StageTime::seconds(decay_seconds, sample_rate),
  }
}

///|
priv struct HitVoice {
  oscillator : @dsp.Oscillator
  envelope : @dsp.Adsr
  mut step : @dsp.PhaseStep
  zero : @dsp.StageTime
  silent : @dsp.SustainLevel
}

///|
fn HitVoice::strike(self : HitVoice, hit : Hit) -> Unit {
  self.step = hit.step
  self.oscillator.reset()
  self.envelope.gate_on_with(
    attack=self.zero,
    decay=hit.decay,
    sustain=self.silent,
    release=self.zero,
  )
}

///|
fn HitVoice::render(
  self : HitVoice,
  output : @dsp.AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      self.oscillator.tick_sine(step=self.step) * self.envelope.tick(),
    )
  }
}

///|
pub struct StepHits {
  /// Play the original loop again after a fill.
  main : @transport.Cue[Hit]
  priv sequencer : @transport.Sequencer[Hit]
  priv voice : HitVoice
  priv frames : @meter.BlockFrames
  priv length : Int32
}

///|
pub fn StepHits::StepHits(
  steps : @transport.Steps[Hit],
  tempo : @meter.Tempo,
  context~ : @dsp.DspContext,
) -> StepHits raise {
  let sample_rate = context.sample_rate
  let zero = @dsp.StageTime::seconds(0.0, sample_rate)
  let silent = @dsp.SustainLevel(0.0)
  let sequencer = @transport.Sequencer(
    steps,
    tempo,
    sample_rate=@meter.SampleRate(sample_rate.hz),
  )
  {
    main: sequencer.track.main,
    sequencer,
    voice: {
      oscillator: @dsp.Oscillator(),
      envelope: @dsp.Adsr(attack=zero, decay=zero, sustain=silent, release=zero),
      step: @dsp.PhaseStep::from_hz(0.0, sample_rate),
      zero,
      silent,
    },
    frames: @meter.BlockFrames(context.block_size),
    length: context.block_size,
  }
}

///|
pub fn StepHits::start(self : StepHits) -> Unit {
  self.sequencer.start()
}

///|
pub fn StepHits::stop(self : StepHits) -> Unit {
  self.sequencer.stop()
}

///|
pub fn StepHits::is_running(self : StepHits) -> Bool {
  self.sequencer.is_running()
}

///|
/// Bind another pattern before rendering. Call cue.play() to switch loops.
pub fn StepHits::cue(
  self : StepHits,
  steps : @transport.Steps[Hit],
) -> @transport.Cue[Hit] {
  self.sequencer.track.cue(steps)
}

///|
pub fn StepHits::set_tempo(self : StepHits, tempo : @meter.Tempo) -> Unit {
  self.sequencer.set_tempo(tempo)
}

///|
/// Render one block. Returns whether playback moved. When it did not, only
/// the last hit's decay is rendered: the player is stopped, or `is_running()`
/// is still true and the clock has reached its limit.
pub fn StepHits::render_block(
  self : StepHits,
  output : @dsp.AudioBuffer,
) -> Bool {
  let block = self.sequencer.next_block(self.frames)
  let mut rendered = 0
  if block is Some(block) {
    while self.sequencer.track.next_hit(block)
          is Some({ offset, payload: Some(hit), .. }) {
      self.voice.render(output, rendered, offset)
      self.voice.strike(hit)
      rendered = offset
    }
  }
  self.voice.render(output, rendered, self.length)
  block is Some(_)
}
