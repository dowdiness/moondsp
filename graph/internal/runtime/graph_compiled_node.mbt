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
    mut attack_ms~ : Double,
    mut decay_ms~ : Double,
    mut sustain~ : Double,
    mut release_ms~ : Double,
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
fn compile_node(node : DspNode, samples : @dsp.SampleStore) -> CompiledNode {
  let input = node.input0()
  match node.kind() {
    Constant => Constant(value=node.value0())
    Oscillator if input >= 0 =>
      OscillatorFrom(input~, waveform=node.waveform(), osc=Oscillator())
    Oscillator =>
      Oscillator(
        frequency=node.value0(),
        waveform=node.waveform(),
        osc=Oscillator(),
      )
    Noise => Noise(Noise(node.seed()))
    SamplePlayer =>
      SamplePlayer(
        number=node.value0(),
        pitch=node.value1(),
        speed=node.value2(),
        begin=node.value3(),
        end=node.value4(),
        player=@dsp.SamplePlayer(samples),
      )
    Adsr =>
      Adsr(
        attack_ms=node.value0(),
        decay_ms=node.value1(),
        sustain=node.value2(),
        release_ms=node.value3(),
        env=Adsr(
          attack_ms=node.value0(),
          decay_ms=node.value1(),
          sustain=node.value2(),
          release_ms=node.value3(),
        ),
      )
    Biquad =>
      Biquad(
        input~,
        mode=node.filter_mode(),
        cutoff=node.value0(),
        q=node.value1(),
        filter=Biquad(),
      )
    Delay => Delay(input~, line=delay_line(node))
    Gain if node.input1() >= 0 =>
      EnvelopeGain(input~, envelope=node.input1(), amount=node.value0())
    Gain => Gain(input~, amount=node.value0())
    Mul => Mul(left=input, right=node.input1())
    Mix => Mix(left=input, right=node.input1())
    Clip => Clip(input~, threshold=node.value0())
    Output => Output(input~)
    Pan => Pan(input~, position=node.value0())
    StereoGain => StereoGain(input~, amount=node.value0())
    StereoClip => StereoClip(input~, threshold=node.value0())
    StereoBiquad =>
      StereoBiquad(
        input~,
        mode=node.filter_mode(),
        cutoff=node.value0(),
        q=node.value1(),
        left=Biquad(),
        right=Biquad(),
      )
    StereoDelay =>
      StereoDelay(input~, left=delay_line(node), right=delay_line(node))
    StereoMixDown => StereoMixDown(input~)
    StereoOutput => StereoOutput(input~)
  }
}

///|
fn delay_line(node : DspNode) -> DelayLine {
  DelayLine(
    node.delay_max_samples(),
    delay_samples=node.delay_samples(),
    feedback=node.value0(),
  )
}

///|
/// Set a parameter `@model.param_domain` gave a domain for, to a value in it.
fn CompiledNode::set(
  self : CompiledNode,
  slot : GraphParamSlot,
  value : Double,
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
        Value0 => node.attack_ms = value
        Value1 => node.decay_ms = value
        Value2 => node.sustain = value
        _ => node.release_ms = value
      }
      node.env.set_parameters(
        attack_ms=node.attack_ms,
        decay_ms=node.decay_ms,
        sustain=node.sustain,
        release_ms=node.release_ms,
      )
    }
    (Biquad(_) as node, Value0) => node.cutoff = value
    (Biquad(_) as node, Value1) => node.q = value
    (StereoBiquad(_) as node, Value0) => node.cutoff = value
    (StereoBiquad(_) as node, Value1) => node.q = value
    (Delay(line~, ..), Value0) => line.set_feedback(value)
    (Delay(line~, ..), DelaySamples) => line.set_delay_samples(value.to_int())
    (StereoDelay(left~, right~, ..), Value0) => {
      left.set_feedback(value)
      right.set_feedback(value)
    }
    (StereoDelay(left~, right~, ..), DelaySamples) => {
      left.set_delay_samples(value.to_int())
      right.set_delay_samples(value.to_int())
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
fn CompiledNode::reset(self : CompiledNode, template : DspNode) -> Unit {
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
      node.attack_ms = template.value0()
      node.decay_ms = template.value1()
      node.sustain = template.value2()
      node.release_ms = template.value3()
      env.set_parameters(
        attack_ms=node.attack_ms,
        decay_ms=node.decay_ms,
        sustain=node.sustain,
        release_ms=node.release_ms,
      )
      env.reset()
    }
    Biquad(filter~, ..) as node => {
      node.cutoff = template.value0()
      node.q = template.value1()
      filter.reset()
    }
    Delay(line~, ..) => reset_delay_line(line, template)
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
      reset_delay_line(left, template)
      reset_delay_line(right, template)
    }
    Mul(_) | Mix(_) | Output(_) | StereoMixDown(_) | StereoOutput(_) => ()
  }
}

///|
fn reset_delay_line(line : DelayLine, template : DspNode) -> Unit {
  line.set_feedback(template.value0())
  line.set_delay_samples(template.delay_samples())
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
