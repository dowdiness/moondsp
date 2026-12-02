///|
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
    mut attack~ : Double,
    mut decay~ : Double,
    mut sustain~ : Double,
    mut release~ : Double,
    env~ : Adsr,
  )
  Biquad(
    input~ : Int32,
    mode~ : BiquadMode,
    mut cutoff~ : Double,
    mut q~ : Double,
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
    mut cutoff~ : Double,
    mut q~ : Double,
    left~ : Biquad,
    right~ : Biquad,
  )
  StereoDelay(input~ : Int32, left~ : DelayLine, right~ : DelayLine)
  StereoMixDown(input~ : Int32)
  StereoOutput(input~ : Int32)
}

///|
/// Build `node`'s runtime state for its inferred `channels` at `sample_rate`
/// Hz, converting its authored seconds to samples.
fn compile_node(
  node : DspNode,
  channels : Channels,
  samples : @dsp.SampleStore,
  sample_rate : Double,
) -> CompiledNode {
  let input = node.input0()
  match (node.kind(), channels) {
    (Constant, _) => Constant(value=node.value0())
    (Oscillator, _) if input >= 0 =>
      OscillatorFrom(input~, waveform=node.waveform(), osc=Oscillator())
    (Oscillator, _) =>
      Oscillator(
        frequency=node.value0(),
        waveform=node.waveform(),
        osc=Oscillator(),
      )
    (Noise, _) => Noise(Noise(node.seed()))
    (SamplePlayer, _) =>
      SamplePlayer(
        number=node.value0(),
        pitch=node.value1(),
        speed=node.value2(),
        begin=node.value3(),
        end=node.value4(),
        player=@dsp.SamplePlayer(samples),
      )
    (Adsr, _) =>
      Adsr(
        attack=node.value0(),
        decay=node.value1(),
        sustain=node.value2(),
        release=node.value3(),
        env=Adsr(
          attack=node.value0() * sample_rate,
          decay=node.value1() * sample_rate,
          sustain=node.value2(),
          release=node.value3() * sample_rate,
        ),
      )
    (Biquad, Mono) =>
      Biquad(
        input~,
        mode=node.filter_mode(),
        cutoff=node.value0(),
        q=node.value1(),
        filter=Biquad(),
      )
    (Biquad, Stereo) =>
      StereoBiquad(
        input~,
        mode=node.filter_mode(),
        cutoff=node.value0(),
        q=node.value1(),
        left=Biquad(),
        right=Biquad(),
      )
    (Delay, Mono) => Delay(input~, line=delay_line(node, sample_rate))
    (Delay, Stereo) =>
      StereoDelay(
        input~,
        left=delay_line(node, sample_rate),
        right=delay_line(node, sample_rate),
      )
    (Gain, _) if node.input1() >= 0 =>
      EnvelopeGain(input~, envelope=node.input1(), amount=node.value0())
    (Gain, Mono) => Gain(input~, amount=node.value0())
    (Gain, Stereo) => StereoGain(input~, amount=node.value0())
    (Mul, _) => Mul(left=input, right=node.input1())
    (Mix, _) => Mix(left=input, right=node.input1())
    (Clip, Mono) => Clip(input~, threshold=node.value0())
    (Clip, Stereo) => StereoClip(input~, threshold=node.value0())
    (Output, Mono) => Output(input~)
    (Output, Stereo) => StereoOutput(input~)
    (Pan, _) => Pan(input~, position=node.value0())
    (StereoMixDown, _) => StereoMixDown(input~)
  }
}

///|
/// The whole number of samples nearest `seconds` at `sample_rate` Hz.
fn seconds_to_samples(seconds : Double, sample_rate : Double) -> Int32 {
  (seconds * sample_rate).round().to_int()
}

///|
fn delay_line(node : DspNode, sample_rate : Double) -> DelayLine {
  DelayLine(
    seconds_to_samples(node.max_delay(), sample_rate),
    delay_samples=seconds_to_samples(node.delay_time(), sample_rate),
    feedback=node.value0(),
  )
}

///|
/// Give an `Adsr` node's envelope its authored seconds as samples at
/// `sample_rate` Hz.
fn CompiledNode::update_envelope(
  self : CompiledNode,
  sample_rate : Double,
) -> Unit {
  if self is Adsr(attack~, decay~, sustain~, release~, env~) {
    env.set_parameters(
      attack=attack * sample_rate,
      decay=decay * sample_rate,
      sustain~,
      release=release * sample_rate,
    )
  }
}

///|
/// Set a parameter `@model.param_domain` gave a domain for, to a value in it.
/// Times are seconds, converted at the graph's `sample_rate` Hz.
fn CompiledNode::set(
  self : CompiledNode,
  slot : GraphParamSlot,
  value : Double,
  sample_rate : Double,
) -> Unit {
  match (self, slot) {
    (Constant(_) as node, Value0) => node.value = value
    (Oscillator(_) as node, Value0) => node.frequency = value
    (SamplePlayer(_) as node, Value0) => node.number = value
    (SamplePlayer(_) as node, Value1) => node.pitch = value
    (SamplePlayer(_) as node, Value2) => node.speed = value
    (SamplePlayer(_) as node, Value3) => node.begin = value
    (SamplePlayer(_) as node, Value4) => node.end = value
    (Adsr(_) as node, Value0 | Value1 | Value2 | Value3) => {
      match slot {
        Value0 => node.attack = value
        Value1 => node.decay = value
        Value2 => node.sustain = value
        _ => node.release = value
      }
      node.update_envelope(sample_rate)
    }
    (Biquad(_) as node, Value0) => node.cutoff = value
    (Biquad(_) as node, Value1) => node.q = value
    (StereoBiquad(_) as node, Value0) => node.cutoff = value
    (StereoBiquad(_) as node, Value1) => node.q = value
    (Delay(line~, ..), Value0) => line.set_feedback(value)
    (Delay(line~, ..), DelayTime) =>
      line.set_delay_samples(seconds_to_samples(value, sample_rate))
    (StereoDelay(left~, right~, ..), Value0) => {
      left.set_feedback(value)
      right.set_feedback(value)
    }
    (StereoDelay(left~, right~, ..), DelayTime) => {
      let delay = seconds_to_samples(value, sample_rate)
      left.set_delay_samples(delay)
      right.set_delay_samples(delay)
    }
    (Gain(_) as node, Value0) => node.amount = value
    (EnvelopeGain(_) as node, Value0) => node.amount = value
    (StereoGain(_) as node, Value0) => node.amount = value
    (Clip(_) as node, Value0) => node.threshold = value
    (StereoClip(_) as node, Value0) => node.threshold = value
    (Pan(_) as node, Value0) => node.position = value
    _ => ()
  }
}

///|
/// Restore `template`'s parameters, at the graph's `sample_rate` Hz, and
/// clear the running state.
fn CompiledNode::reset(
  self : CompiledNode,
  template : DspNode,
  sample_rate : Double,
) -> Unit {
  match self {
    Constant(_) as node => node.value = template.value0()
    Oscillator(osc~, ..) as node => {
      node.frequency = template.value0()
      osc.reset()
    }
    OscillatorFrom(osc~, ..) => osc.reset()
    Noise(noise) => noise.reset(template.seed())
    SamplePlayer(player~, ..) as node => {
      node.number = template.value0()
      node.pitch = template.value1()
      node.speed = template.value2()
      node.begin = template.value3()
      node.end = template.value4()
      player.reset()
    }
    Adsr(env~, ..) as node => {
      node.attack = template.value0()
      node.decay = template.value1()
      node.sustain = template.value2()
      node.release = template.value3()
      node.update_envelope(sample_rate)
      env.reset()
    }
    Biquad(filter~, ..) as node => {
      node.cutoff = template.value0()
      node.q = template.value1()
      filter.reset()
    }
    Delay(line~, ..) => reset_delay_line(line, template, sample_rate)
    Gain(_) as node => node.amount = template.value0()
    EnvelopeGain(_) as node => node.amount = template.value0()
    StereoGain(_) as node => node.amount = template.value0()
    Clip(_) as node => node.threshold = template.value0()
    StereoClip(_) as node => node.threshold = template.value0()
    Pan(_) as node => node.position = template.value0()
    StereoBiquad(left~, right~, ..) as node => {
      node.cutoff = template.value0()
      node.q = template.value1()
      left.reset()
      right.reset()
    }
    StereoDelay(left~, right~, ..) => {
      reset_delay_line(left, template, sample_rate)
      reset_delay_line(right, template, sample_rate)
    }
    Mul(_) | Mix(_) | Output(_) | StereoMixDown(_) | StereoOutput(_) => ()
  }
}

///|
fn reset_delay_line(
  line : DelayLine,
  template : DspNode,
  sample_rate : Double,
) -> Unit {
  line.set_feedback(template.value0())
  line.set_delay_samples(seconds_to_samples(template.delay_time(), sample_rate))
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
