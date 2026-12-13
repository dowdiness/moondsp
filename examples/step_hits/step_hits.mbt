///|
pub struct Hit {
  priv step : @dsp.PhaseStep
  priv decay : @dsp.StageTime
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
  self.envelope.configure(
    attack=self.zero,
    decay=hit.decay,
    sustain=self.silent,
    release=self.zero,
  )
  self.oscillator.reset()
  self.envelope.gate_on()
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
  priv sequencer : @transport.Sequencer[Hit]
  priv voice : HitVoice
  priv frames : @transport.BlockFrames
  priv length : Int32
}

///|
pub fn StepHits::StepHits(
  steps : @transport.Steps[Hit],
  tempo : @transport.Tempo,
  context~ : @dsp.DspContext,
) -> StepHits raise {
  let sample_rate = context.sample_rate()
  let zero = @dsp.StageTime::seconds(0.0, sample_rate)
  let silent = @dsp.SustainLevel(0.0)
  {
    sequencer: @transport.Sequencer(
      steps,
      tempo,
      sample_rate=@transport.SampleRate(sample_rate.hz()),
    ),
    voice: {
      oscillator: @dsp.Oscillator(),
      envelope: @dsp.Adsr(attack=zero, decay=zero, sustain=silent, release=zero),
      step: @dsp.PhaseStep::from_hz(0.0, sample_rate),
      zero,
      silent,
    },
    frames: @transport.BlockFrames(context.block_size()),
    length: context.block_size(),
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
pub fn StepHits::play(self : StepHits, steps : @transport.Steps[Hit]) -> Unit {
  self.sequencer.play(steps)
}

///|
pub fn StepHits::set_tempo(self : StepHits, tempo : @transport.Tempo) -> Unit {
  self.sequencer.set_tempo(tempo)
}

///|
pub fn StepHits::render_block(
  self : StepHits,
  output : @dsp.AudioBuffer,
) -> @transport.BlockStatus {
  let status = self.sequencer.begin_block(self.frames)
  let mut cursor = 0
  while self.sequencer.next_onset() is { offset: at, payload: Some(hit), } {
    self.voice.render(output, cursor, at)
    self.voice.strike(hit)
    cursor = at
  }
  self.voice.render(output, cursor, self.length)
  status
}
