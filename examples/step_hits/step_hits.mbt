///|
/// One hit, prepared before playing: its pitch and how long it rings.
pub struct Hit {
  priv step : @dsp.PhaseStep
  priv decay : @dsp.StageLength
}

///|
/// A hit at `pitch_hz` that decays to silence over `decay_seconds`.
pub fn Hit::Hit(
  pitch_hz : Double,
  decay_seconds~ : Double,
  sample_rate~ : @dsp.SampleRate,
) -> Hit raise @dsp.DspValueError {
  {
    step: @dsp.PhaseStep(pitch_hz, sample_rate),
    decay: @dsp.StageLength(decay_seconds, sample_rate),
  }
}

///|
/// One sine voice with a decaying envelope. A hit restarts it.
priv struct HitVoice {
  oscillator : @dsp.Oscillator
  envelope : @dsp.Adsr
  mut step : @dsp.PhaseStep
  zero : @dsp.StageLength
  silent : @dsp.SustainLevel
}

///|
fn HitVoice::strike(self : HitVoice, hit : Hit) -> Unit {
  self.step = hit.step
  self.envelope.set_parameters(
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
    output.set(i, self.oscillator.tick(step=self.step) * self.envelope.tick())
  }
}

///|
/// A step sequencer of hits driving one voice, without a graph: each onset
/// restarts the voice at its sample in the block.
pub struct StepHits {
  priv sequencer : @transport.Sequencer[Hit]
  priv voice : HitVoice
  priv frames : @transport.BlockFrames
  priv length : Int32
}

///|
/// A stopped `steps` cycle at `tempo`, rendering blocks of `context`; a
/// `None` step rests.
pub fn StepHits::StepHits(
  steps : Array[Hit?],
  tempo : @transport.Tempo,
  context~ : @dsp.DspContext,
) -> StepHits raise {
  let sample_rate = context.sample_rate()
  let zero = @dsp.StageLength(0.0, sample_rate)
  let silent = @dsp.SustainLevel(0.0)
  {
    sequencer: @transport.Sequencer(steps, tempo, sample_rate=sample_rate.hz()),
    voice: {
      oscillator: @dsp.Oscillator(),
      envelope: @dsp.Adsr(attack=zero, decay=zero, sustain=silent, release=zero),
      step: @dsp.PhaseStep(0.0, sample_rate),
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
/// Stop sequencing; a ringing hit keeps decaying.
pub fn StepHits::stop(self : StepHits) -> Unit {
  self.sequencer.stop()
}

///|
/// Render the next block into `output`. A refused block leaves the voice
/// ringing and plays no new hit.
pub fn StepHits::render_block(
  self : StepHits,
  output : @dsp.AudioBuffer,
) -> @transport.TransportError? {
  let refused = self.sequencer.begin_block(self.frames)
  let mut cursor = 0
  while self.sequencer.next_onset() is Some(hit) {
    let at = self.sequencer.onset_offset()
    self.voice.render(output, cursor, at)
    self.voice.strike(hit)
    cursor = at
  }
  self.voice.render(output, cursor, self.length)
  refused
}
