///|
/// A node's runtime state. Its parameters are fields of its own, which
/// `assign` writes and `reset` restores from the node it was compiled from.
/// Each input is the input's first lane; a node of `channels` reads and
/// writes that many lanes from its input's and its own first lane.
priv enum CompiledNode {
  Constant(mut value~ : Double)
  Oscillator(
    mut step~ : @dsp.PhaseStep,
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  OscillatorFrom(
    input~ : Int32,
    phase~ : Int32?,
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  Noise(Noise)
  SamplePlayer(
    mut number~ : @dsp.SampleNumber,
    mut pitch~ : Double,
    mut speed~ : Double,
    mut begin~ : @dsp.SliceFraction,
    mut end~ : @dsp.SliceFraction,
    player~ : @dsp.SamplePlayer,
  )
  Adsr(
    mut attack~ : @dsp.StageLength,
    mut decay~ : @dsp.StageLength,
    mut sustain~ : @dsp.SustainLevel,
    mut release~ : @dsp.StageLength,
    env~ : Adsr,
  )
  /// One filter per channel.
  Biquad(
    input~ : Int32,
    channels~ : Channels,
    mode~ : BiquadMode,
    mut cutoff~ : @dsp.CutoffFrequency,
    mut q~ : @dsp.QFactor,
    filters~ : FixedArray[Biquad],
  )
  /// One line per channel.
  Delay(input~ : Int32, channels~ : Channels, lines~ : FixedArray[DelayLine])
  Gain(input~ : Int32, channels~ : Channels, mut amount~ : Double)
  EnvelopeGain(input~ : Int32, envelope~ : Int32, mut amount~ : Double)
  Mul(left~ : Int32, right~ : Int32)
  Mix(left~ : Int32, right~ : Int32)
  Clip(input~ : Int32, channels~ : Channels, mut threshold~ : Double)
  Output(input~ : Int32, channels~ : Channels)
  /// The gains derive from `position` once per block.
  Pan(
    input~ : Int32,
    mut position~ : @dsp.PanPosition,
    mut left_gain~ : Double,
    mut right_gain~ : Double,
  )
  StereoMixDown(input~ : Int32)
}

///|
/// Build `node`'s runtime state for its inferred `channels` at
/// `sample_rate`, converting its authored seconds to samples. `node`'s
/// parameters are in their domains at `sample_rate`; the state reads its
/// inputs from the first lanes `lanes`, in input order.
fn compile_node(
  node : DspNode[Int32],
  channels : Channels,
  lanes : Array[Int32],
  samples : @dsp.SampleStore,
  sample_rate : @dsp.SampleRate,
) -> CompiledNode {
  let width = channels.width()
  match node {
    Constant(value~) => Constant(value~)
    OscillatorFrom(waveform~, phase~, ..) =>
      OscillatorFrom(
        input=lanes[0],
        phase=phase.map(_ => lanes[1]),
        waveform~,
        osc=Oscillator(),
      )
    Oscillator(waveform~, frequency~) =>
      Oscillator(
        step=@dsp.PhaseStep::or_abort(frequency, sample_rate),
        waveform~,
        osc=Oscillator(),
      )
    Noise(seed~) => Noise(Noise(seed))
    SamplePlayer(number~, pitch~, speed~, begin~, end~) =>
      SamplePlayer(
        number=@dsp.SampleNumber::or_abort(number),
        pitch~,
        speed~,
        begin=@dsp.SliceFraction::or_abort(begin),
        end=@dsp.SliceFraction::or_abort(end),
        player=@dsp.SamplePlayer(samples),
      )
    Adsr(attack~, decay~, sustain~, release~) => {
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
    Biquad(mode~, cutoff~, q~, ..) =>
      Biquad(
        input=lanes[0],
        channels~,
        mode~,
        cutoff=@dsp.CutoffFrequency::or_abort(cutoff, sample_rate),
        q=@dsp.QFactor::or_abort(q),
        filters=FixedArray::makei(width, _ => Biquad()),
      )
    Delay(max_delay~, delay_time~, feedback~, ..) =>
      Delay(
        input=lanes[0],
        channels~,
        lines=FixedArray::makei(width, _ => {
          delay_line(max_delay, delay_time, feedback, sample_rate)
        }),
      )
    Gain(envelope=Some(_), amount~, ..) =>
      EnvelopeGain(input=lanes[0], envelope=lanes[1], amount~)
    Gain(envelope=None, amount~, ..) => Gain(input=lanes[0], channels~, amount~)
    Mul(_) => Mul(left=lanes[0], right=lanes[1])
    Mix(_) => Mix(left=lanes[0], right=lanes[1])
    Clip(threshold~, ..) => Clip(input=lanes[0], channels~, threshold~)
    Output(_) => Output(input=lanes[0], channels~)
    Pan(position~, ..) =>
      Pan(
        input=lanes[0],
        position=@dsp.PanPosition::or_abort(position),
        left_gain=0.0,
        right_gain=0.0,
      )
    StereoMixDown(_) => StereoMixDown(input=lanes[0])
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
    (Oscillator(_) as node, Frequency) =>
      node.step = @dsp.PhaseStep::or_abort(value, sample_rate)
    (SamplePlayer(_) as node, Number) =>
      node.number = @dsp.SampleNumber::or_abort(value)
    (SamplePlayer(_) as node, Pitch) => node.pitch = value
    (SamplePlayer(_) as node, Speed) => node.speed = value
    (SamplePlayer(_) as node, Begin) =>
      node.begin = @dsp.SliceFraction::or_abort(value)
    (SamplePlayer(_) as node, End) =>
      node.end = @dsp.SliceFraction::or_abort(value)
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
    (Delay(channels~, lines~, ..), Feedback) => {
      let feedback = @dsp.FeedbackAmount::or_abort(value)
      lines[0].set_feedback(feedback)
      if channels is Stereo {
        lines[1].set_feedback(feedback)
      }
    }
    (Delay(channels~, lines~, ..), DelayTime) => {
      let delay = delay_samples(lines[0], value, sample_rate)
      lines[0].set_delay_samples(delay)
      if channels is Stereo {
        lines[1].set_delay_samples(delay)
      }
    }
    (Gain(_) as node, Amount) => node.amount = value
    (EnvelopeGain(_) as node, Amount) => node.amount = value
    (Clip(_) as node, Threshold) => node.threshold = value
    (Pan(_) as node, Position) =>
      node.position = @dsp.PanPosition::or_abort(value)
    _ => abort("a parameter its node does not have")
  }
}

///|
/// Clear the running state and restore the parameters of `source`, the node
/// this was compiled from, at the graph's `sample_rate`. Allocates nothing.
fn CompiledNode::reset(
  self : CompiledNode,
  source : DspNode[Int32],
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, source) {
    (Constant(_) as node, Constant(value~)) => node.value = value
    (Oscillator(osc~, ..) as node, Oscillator(frequency~, ..)) => {
      node.step = @dsp.PhaseStep::or_abort(frequency, sample_rate)
      osc.reset()
    }
    (OscillatorFrom(osc~, ..), _) => osc.reset()
    (Noise(noise), Noise(seed~)) => noise.reset(seed)
    (
      SamplePlayer(player~, ..) as node,
      SamplePlayer(number~, pitch~, speed~, begin~, end~),
    ) => {
      node.number = @dsp.SampleNumber::or_abort(number)
      node.pitch = pitch
      node.speed = speed
      node.begin = @dsp.SliceFraction::or_abort(begin)
      node.end = @dsp.SliceFraction::or_abort(end)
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
    (Biquad(channels~, filters~, ..) as node, Biquad(cutoff~, q~, ..)) => {
      node.cutoff = @dsp.CutoffFrequency::or_abort(cutoff, sample_rate)
      node.q = @dsp.QFactor::or_abort(q)
      filters[0].reset()
      if channels is Stereo {
        filters[1].reset()
      }
    }
    (Delay(channels~, lines~, ..), Delay(delay_time~, feedback~, ..)) => {
      reset_delay_line(lines[0], delay_time, feedback, sample_rate)
      if channels is Stereo {
        reset_delay_line(lines[1], delay_time, feedback, sample_rate)
      }
    }
    (Gain(_) as node, Gain(amount~, ..)) => node.amount = amount
    (EnvelopeGain(_) as node, Gain(amount~, ..)) => node.amount = amount
    (Clip(_) as node, Clip(threshold~, ..)) => node.threshold = threshold
    (Pan(_) as node, Pan(position~, ..)) =>
      node.position = @dsp.PanPosition::or_abort(position)
    (Mul(_) | Mix(_) | Output(_) | StereoMixDown(_), _) => ()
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
    (Biquad(filters=old, ..), Biquad(channels~, filters=new, ..)) => {
      new[0].copy_state_from(old[0])
      if channels is Stereo {
        new[1].copy_state_from(old[1])
      }
    }
    (Delay(lines=old, ..), Delay(channels~, lines=new, ..)) => {
      ignore(new[0].copy_state_from(old[0]))
      if channels is Stereo {
        ignore(new[1].copy_state_from(old[1]))
      }
    }
    _ => ()
  }
}
