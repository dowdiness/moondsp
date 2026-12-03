///|
/// A node's runtime state. Its parameters are fields of its own, which
/// `assign` writes and `reset` restores from the node it was compiled from.
priv enum CompiledNode {
  Constant(mut value~ : Double)
  Oscillator(
    mut frequency~ : Double,
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  OscillatorFrom(input~ : Int32, waveform~ : @dsp.Waveform, osc~ : Oscillator)
  Noise(Noise)
  SamplePlayer(
    mut number~ : Double,
    mut pitch~ : Double,
    mut speed~ : Double,
    mut begin~ : Double,
    mut end~ : Double,
    player~ : @dsp.SamplePlayer,
  )
  Adsr(
    mut attack~ : @dsp.StageLength,
    mut decay~ : @dsp.StageLength,
    mut sustain~ : @dsp.SustainLevel,
    mut release~ : @dsp.StageLength,
    env~ : Adsr,
  )
  Biquad(
    input~ : Int32,
    mode~ : BiquadMode,
    mut cutoff~ : @dsp.CutoffFrequency,
    mut q~ : @dsp.QFactor,
    filter~ : Biquad,
  )
  Delay(input~ : Int32, line~ : DelayLine)
  Gain(input~ : Int32, mut amount~ : Double)
  EnvelopeGain(input~ : Int32, envelope~ : Int32, mut amount~ : Double)
  Mul(left~ : Int32, right~ : Int32)
  Mix(left~ : Int32, right~ : Int32)
  Clip(input~ : Int32, mut threshold~ : Double)
  Output(input~ : Int32)
  Pan(input~ : Int32, mut position~ : Double)
  StereoGain(input~ : Int32, mut amount~ : Double)
  StereoClip(input~ : Int32, mut threshold~ : Double)
  StereoBiquad(
    input~ : Int32,
    mode~ : BiquadMode,
    mut cutoff~ : @dsp.CutoffFrequency,
    mut q~ : @dsp.QFactor,
    left~ : Biquad,
    right~ : Biquad,
  )
  StereoDelay(input~ : Int32, left~ : DelayLine, right~ : DelayLine)
  StereoMixDown(input~ : Int32)
  StereoOutput(input~ : Int32)
}

///|
/// Build `node`'s runtime state for its inferred `channels` at
/// `sample_rate`, converting its authored seconds to samples. `node`'s
/// parameters are in their domains at `sample_rate`; the state reads its
/// inputs from `lanes`, in input order.
fn compile_node(
  node : DspNode,
  channels : Channels,
  lanes : Array[Int32],
  samples : @dsp.SampleStore,
  sample_rate : @dsp.SampleRate,
) -> CompiledNode {
  match (node, channels) {
    (Constant(value~), _) => Constant(value~)
    (OscillatorFrom(waveform~, ..), _) =>
      OscillatorFrom(input=lanes[0], waveform~, osc=Oscillator())
    (Oscillator(waveform~, frequency~), _) =>
      Oscillator(frequency~, waveform~, osc=Oscillator())
    (Noise(seed~), _) => Noise(Noise(seed))
    (SamplePlayer(number~, pitch~, speed~, begin~, end~), _) =>
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin~,
        end~,
        player=@dsp.SamplePlayer(samples),
      )
    (Adsr(attack~, decay~, sustain~, release~), _) => {
      let attack = @dsp.StageLength::or_abort(attack, sample_rate)
      let decay = @dsp.StageLength::or_abort(decay, sample_rate)
      let sustain = @dsp.SustainLevel::or_abort(sustain)
      let release = @dsp.StageLength::or_abort(release, sample_rate)
      Adsr(
        attack~,
        decay~,
        sustain~,
        release~,
        env=@dsp.Adsr::Adsr(attack~, decay~, sustain~, release~),
      )
    }
    (Biquad(mode~, cutoff~, q~, ..), Mono) =>
      Biquad(
        input=lanes[0],
        mode~,
        cutoff=@dsp.CutoffFrequency::or_abort(cutoff, sample_rate),
        q=@dsp.QFactor::or_abort(q),
        filter=Biquad(),
      )
    (Biquad(mode~, cutoff~, q~, ..), Stereo) =>
      StereoBiquad(
        input=lanes[0],
        mode~,
        cutoff=@dsp.CutoffFrequency::or_abort(cutoff, sample_rate),
        q=@dsp.QFactor::or_abort(q),
        left=Biquad(),
        right=Biquad(),
      )
    (Delay(max_delay~, delay_time~, feedback~, ..), Mono) =>
      Delay(
        input=lanes[0],
        line=delay_line(max_delay, delay_time, feedback, sample_rate),
      )
    (Delay(max_delay~, delay_time~, feedback~, ..), Stereo) =>
      StereoDelay(
        input=lanes[0],
        left=delay_line(max_delay, delay_time, feedback, sample_rate),
        right=delay_line(max_delay, delay_time, feedback, sample_rate),
      )
    (Gain(envelope=Some(_), amount~, ..), _) =>
      EnvelopeGain(input=lanes[0], envelope=lanes[1], amount~)
    (Gain(envelope=None, amount~, ..), Mono) => Gain(input=lanes[0], amount~)
    (Gain(envelope=None, amount~, ..), Stereo) =>
      StereoGain(input=lanes[0], amount~)
    (Mul(_), _) => Mul(left=lanes[0], right=lanes[1])
    (Mix(_), _) => Mix(left=lanes[0], right=lanes[1])
    (Clip(threshold~, ..), Mono) => Clip(input=lanes[0], threshold~)
    (Clip(threshold~, ..), Stereo) => StereoClip(input=lanes[0], threshold~)
    (Output(_), Mono) => Output(input=lanes[0])
    (Output(_), Stereo) => StereoOutput(input=lanes[0])
    (Pan(position~, ..), _) => Pan(input=lanes[0], position~)
    (StereoMixDown(_), _) => StereoMixDown(input=lanes[0])
  }
}

///|
/// The whole number of samples nearest `seconds` at `sample_rate`.
fn seconds_to_samples(seconds : Double, sample_rate : @dsp.SampleRate) -> Int32 {
  (seconds * sample_rate.hz()).round().to_int()
}

///|
/// The delay of `seconds`, in its domain, for `line` at `sample_rate`.
fn delay_samples(
  line : DelayLine,
  seconds : Double,
  sample_rate : @dsp.SampleRate,
) -> @dsp.DelaySamples {
  @dsp.DelaySamples::or_abort(
    seconds_to_samples(seconds, sample_rate),
    capacity=line.max_delay_samples(),
  )
}

///|
/// A delay line holding `max_delay` seconds, and at least one sample, at
/// `sample_rate`, delaying by `delay_time` seconds; both are in their domain.
fn delay_line(
  max_delay : Double,
  delay_time : Double,
  feedback : Double,
  sample_rate : @dsp.SampleRate,
) -> DelayLine {
  let capacity = seconds_to_samples(max_delay, sample_rate).max(1)
  DelayLine(
    @dsp.DelaySamples::or_abort(
      seconds_to_samples(delay_time, sample_rate),
      capacity~,
    ),
    feedback=@dsp.FeedbackAmount::or_abort(feedback),
  )
}

///|
/// Set `param` to `value`, which lies in its domain at the graph's
/// `sample_rate`, with the state derived from it. Allocates nothing.
fn CompiledNode::assign(
  self : CompiledNode,
  param : GraphParam,
  value : Double,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, param) {
    (Constant(_) as node, Value) => node.value = value
    (Oscillator(_) as node, Frequency) => node.frequency = value
    (SamplePlayer(_) as node, Number) => node.number = value
    (SamplePlayer(_) as node, Pitch) => node.pitch = value
    (SamplePlayer(_) as node, Speed) => node.speed = value
    (SamplePlayer(_) as node, Begin) => node.begin = value
    (SamplePlayer(_) as node, End) => node.end = value
    (Adsr(env~, ..) as node, Attack | Decay | Sustain | Release) => {
      match param {
        Attack => node.attack = @dsp.StageLength::or_abort(value, sample_rate)
        Decay => node.decay = @dsp.StageLength::or_abort(value, sample_rate)
        Sustain => node.sustain = @dsp.SustainLevel::or_abort(value)
        _ => node.release = @dsp.StageLength::or_abort(value, sample_rate)
      }
      env.set_parameters(
        attack=node.attack,
        decay=node.decay,
        sustain=node.sustain,
        release=node.release,
      )
    }
    (Biquad(_) as node, Cutoff) =>
      node.cutoff = @dsp.CutoffFrequency::or_abort(value, sample_rate)
    (Biquad(_) as node, Q) => node.q = @dsp.QFactor::or_abort(value)
    (StereoBiquad(_) as node, Cutoff) =>
      node.cutoff = @dsp.CutoffFrequency::or_abort(value, sample_rate)
    (StereoBiquad(_) as node, Q) => node.q = @dsp.QFactor::or_abort(value)
    (Delay(line~, ..), Feedback) =>
      line.set_feedback(@dsp.FeedbackAmount::or_abort(value))
    (Delay(line~, ..), DelayTime) =>
      line.set_delay_samples(delay_samples(line, value, sample_rate))
    (StereoDelay(left~, right~, ..), Feedback) => {
      let feedback = @dsp.FeedbackAmount::or_abort(value)
      left.set_feedback(feedback)
      right.set_feedback(feedback)
    }
    (StereoDelay(left~, right~, ..), DelayTime) => {
      let delay = delay_samples(left, value, sample_rate)
      left.set_delay_samples(delay)
      right.set_delay_samples(delay)
    }
    (Gain(_) as node, Amount) => node.amount = value
    (EnvelopeGain(_) as node, Amount) => node.amount = value
    (StereoGain(_) as node, Amount) => node.amount = value
    (Clip(_) as node, Threshold) => node.threshold = value
    (StereoClip(_) as node, Threshold) => node.threshold = value
    (Pan(_) as node, Position) => node.position = value
    _ => abort("a parameter its node does not have")
  }
}

///|
/// Clear the running state and restore the parameters of `source`, the node
/// this was compiled from, at the graph's `sample_rate`. Allocates nothing.
fn CompiledNode::reset(
  self : CompiledNode,
  source : DspNode,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, source) {
    (Constant(_) as node, Constant(value~)) => node.value = value
    (Oscillator(osc~, ..) as node, Oscillator(frequency~, ..)) => {
      node.frequency = frequency
      osc.reset()
    }
    (OscillatorFrom(osc~, ..), _) => osc.reset()
    (Noise(noise), Noise(seed~)) => noise.reset(seed)
    (
      SamplePlayer(player~, ..) as node,
      SamplePlayer(number~, pitch~, speed~, begin~, end~),
    ) => {
      node.number = number
      node.pitch = pitch
      node.speed = speed
      node.begin = begin
      node.end = end
      player.reset()
    }
    (Adsr(env~, ..) as node, Adsr(attack~, decay~, sustain~, release~)) => {
      node.attack = @dsp.StageLength::or_abort(attack, sample_rate)
      node.decay = @dsp.StageLength::or_abort(decay, sample_rate)
      node.sustain = @dsp.SustainLevel::or_abort(sustain)
      node.release = @dsp.StageLength::or_abort(release, sample_rate)
      env.set_parameters(
        attack=node.attack,
        decay=node.decay,
        sustain=node.sustain,
        release=node.release,
      )
      env.reset()
    }
    (Biquad(filter~, ..) as node, Biquad(cutoff~, q~, ..)) => {
      node.cutoff = @dsp.CutoffFrequency::or_abort(cutoff, sample_rate)
      node.q = @dsp.QFactor::or_abort(q)
      filter.reset()
    }
    (StereoBiquad(left~, right~, ..) as node, Biquad(cutoff~, q~, ..)) => {
      node.cutoff = @dsp.CutoffFrequency::or_abort(cutoff, sample_rate)
      node.q = @dsp.QFactor::or_abort(q)
      left.reset()
      right.reset()
    }
    (Delay(line~, ..), Delay(delay_time~, feedback~, ..)) =>
      reset_delay_line(line, delay_time, feedback, sample_rate)
    (StereoDelay(left~, right~, ..), Delay(delay_time~, feedback~, ..)) => {
      reset_delay_line(left, delay_time, feedback, sample_rate)
      reset_delay_line(right, delay_time, feedback, sample_rate)
    }
    (Gain(_) as node, Gain(amount~, ..)) => node.amount = amount
    (EnvelopeGain(_) as node, Gain(amount~, ..)) => node.amount = amount
    (StereoGain(_) as node, Gain(amount~, ..)) => node.amount = amount
    (Clip(_) as node, Clip(threshold~, ..)) => node.threshold = threshold
    (StereoClip(_) as node, Clip(threshold~, ..)) => node.threshold = threshold
    (Pan(_) as node, Pan(position~, ..)) => node.position = position
    (Mul(_) | Mix(_) | Output(_) | StereoMixDown(_) | StereoOutput(_), _) => ()
    _ => abort("a node reset from another node kind")
  }
}

///|
fn reset_delay_line(
  line : DelayLine,
  delay_time : Double,
  feedback : Double,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  line.set_feedback(@dsp.FeedbackAmount::or_abort(feedback))
  line.set_delay_samples(delay_samples(line, delay_time, sample_rate))
  line.reset()
}

///|
fn CompiledNode::continue_from(self : CompiledNode, old : CompiledNode) -> Unit {
  match (old, self) {
    (
      Oscillator(osc=old, ..)
      | OscillatorFrom(osc=old, ..),
      Oscillator(osc=new, ..)
      | OscillatorFrom(osc=new, ..),
    ) => new.copy_state_from(old)
    (Noise(old), Noise(new)) => new.copy_state_from(old)
    (SamplePlayer(player=old, ..), SamplePlayer(player=new, ..)) =>
      new.copy_state_from(old)
    (Adsr(env=old, ..), Adsr(env=new, ..)) => new.copy_state_from(old)
    (Biquad(filter=old, ..), Biquad(filter=new, ..)) => new.copy_state_from(old)
    (Delay(line=old, ..), Delay(line=new, ..)) =>
      ignore(new.copy_state_from(old))
    (
      StereoBiquad(left=old_left, right=old_right, ..),
      StereoBiquad(left=new_left, right=new_right, ..),
    ) => {
      new_left.copy_state_from(old_left)
      new_right.copy_state_from(old_right)
    }
    (
      StereoDelay(left=old_left, right=old_right, ..),
      StereoDelay(left=new_left, right=new_right, ..),
    ) => {
      ignore(new_left.copy_state_from(old_left))
      ignore(new_right.copy_state_from(old_right))
    }
    _ => ()
  }
}
