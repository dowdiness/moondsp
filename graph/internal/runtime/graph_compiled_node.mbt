///|
/// A node's runtime state. Its parameters are the cells of the model node it
/// was compiled from, which `CompiledGraph::set` writes.
priv enum CompiledNode {
  Constant(value~ : Ref[Double])
  Oscillator(
    frequency~ : Ref[Double],
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  OscillatorFrom(input~ : Int32, waveform~ : @dsp.Waveform, osc~ : Oscillator)
  Noise(Noise)
  SamplePlayer(
    number~ : Ref[Double],
    pitch~ : Ref[Double],
    speed~ : Ref[Double],
    begin~ : Ref[Double],
    end~ : Ref[Double],
    player~ : @dsp.SamplePlayer,
  )
  Adsr(
    attack~ : Ref[Double],
    decay~ : Ref[Double],
    sustain~ : Ref[Double],
    release~ : Ref[Double],
    env~ : Adsr,
  )
  Biquad(
    input~ : Int32,
    mode~ : BiquadMode,
    cutoff~ : Ref[@dsp.CutoffFrequency],
    q~ : Ref[@dsp.QFactor],
    filter~ : Biquad,
  )
  Delay(
    input~ : Int32,
    delay_time~ : Ref[Double],
    feedback~ : Ref[Double],
    line~ : DelayLine,
  )
  Gain(input~ : Int32, amount~ : Ref[Double])
  EnvelopeGain(input~ : Int32, envelope~ : Int32, amount~ : Ref[Double])
  Mul(left~ : Int32, right~ : Int32)
  Mix(left~ : Int32, right~ : Int32)
  Clip(input~ : Int32, threshold~ : Ref[Double])
  Output(input~ : Int32)
  Pan(input~ : Int32, position~ : Ref[Double])
  StereoGain(input~ : Int32, amount~ : Ref[Double])
  StereoClip(input~ : Int32, threshold~ : Ref[Double])
  StereoBiquad(
    input~ : Int32,
    mode~ : BiquadMode,
    cutoff~ : Ref[@dsp.CutoffFrequency],
    q~ : Ref[@dsp.QFactor],
    left~ : Biquad,
    right~ : Biquad,
  )
  StereoDelay(
    input~ : Int32,
    delay_time~ : Ref[Double],
    feedback~ : Ref[Double],
    left~ : DelayLine,
    right~ : DelayLine,
  )
  StereoMixDown(input~ : Int32)
  StereoOutput(input~ : Int32)
}

///|
/// Build `node`'s runtime state for its inferred `channels` at
/// `sample_rate`, converting its authored seconds to samples. The state reads
/// `node`'s parameter cells, which hold values in their domains at
/// `sample_rate`, and its inputs from `lanes`, in input order.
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
      let env = @dsp.Adsr::Adsr(
        attack=@dsp.StageLength::or_abort(attack.val, sample_rate),
        decay=@dsp.StageLength::or_abort(decay.val, sample_rate),
        sustain=@dsp.SustainLevel::or_abort(sustain.val),
        release=@dsp.StageLength::or_abort(release.val, sample_rate),
      )
      Adsr(attack~, decay~, sustain~, release~, env~)
    }
    (Biquad(mode~, cutoff~, q~, ..), Mono) =>
      Biquad(
        input=lanes[0],
        mode~,
        cutoff=Ref(@dsp.CutoffFrequency::or_abort(cutoff.val, sample_rate)),
        q=Ref(@dsp.QFactor::or_abort(q.val)),
        filter=Biquad(),
      )
    (Biquad(mode~, cutoff~, q~, ..), Stereo) =>
      StereoBiquad(
        input=lanes[0],
        mode~,
        cutoff=Ref(@dsp.CutoffFrequency::or_abort(cutoff.val, sample_rate)),
        q=Ref(@dsp.QFactor::or_abort(q.val)),
        left=Biquad(),
        right=Biquad(),
      )
    (Delay(max_delay~, delay_time~, feedback~, ..), Mono) =>
      Delay(
        input=lanes[0],
        delay_time~,
        feedback~,
        line=delay_line(max_delay, delay_time.val, feedback.val, sample_rate),
      )
    (Delay(max_delay~, delay_time~, feedback~, ..), Stereo) =>
      StereoDelay(
        input=lanes[0],
        delay_time~,
        feedback~,
        left=delay_line(max_delay, delay_time.val, feedback.val, sample_rate),
        right=delay_line(max_delay, delay_time.val, feedback.val, sample_rate),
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
/// Give an `Adsr` node's envelope its authored seconds as samples at
/// `sample_rate`.
fn CompiledNode::update_envelope(
  self : CompiledNode,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  if self is Adsr(attack~, decay~, sustain~, release~, env~) {
    env.set_parameters(
      attack=@dsp.StageLength::or_abort(attack.val, sample_rate),
      decay=@dsp.StageLength::or_abort(decay.val, sample_rate),
      sustain=@dsp.SustainLevel::or_abort(sustain.val),
      release=@dsp.StageLength::or_abort(release.val, sample_rate),
    )
  }
}

///|
/// Update the state derived from `param` after its cell changed to `value`,
/// at the graph's `sample_rate`.
fn CompiledNode::refresh(
  self : CompiledNode,
  param : GraphParam,
  value : Double,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, param) {
    (Adsr(_), Attack | Decay | Sustain | Release) =>
      self.update_envelope(sample_rate)
    (Biquad(cutoff~, ..) | StereoBiquad(cutoff~, ..), Cutoff) =>
      cutoff.val = @dsp.CutoffFrequency::or_abort(value, sample_rate)
    (Biquad(q~, ..) | StereoBiquad(q~, ..), Q) =>
      q.val = @dsp.QFactor::or_abort(value)
    (Delay(feedback~, line~, ..), Feedback) =>
      line.set_feedback(@dsp.FeedbackAmount::or_abort(feedback.val))
    (Delay(delay_time~, line~, ..), DelayTime) =>
      line.set_delay_samples(delay_samples(line, delay_time.val, sample_rate))
    (StereoDelay(feedback~, left~, right~, ..), Feedback) => {
      let feedback = @dsp.FeedbackAmount::or_abort(feedback.val)
      left.set_feedback(feedback)
      right.set_feedback(feedback)
    }
    (StereoDelay(delay_time~, left~, right~, ..), DelayTime) => {
      let delay = delay_samples(left, delay_time.val, sample_rate)
      left.set_delay_samples(delay)
      right.set_delay_samples(delay)
    }
    _ => ()
  }
}

///|
/// Clear the running state and derive it again from the parameter cells, at
/// the graph's `sample_rate`. `source` is the node this was compiled from.
fn CompiledNode::reset(
  self : CompiledNode,
  source : DspNode,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, source) {
    (Oscillator(osc~, ..) | OscillatorFrom(osc~, ..), _) => osc.reset()
    (Noise(noise), Noise(seed~)) => noise.reset(seed)
    (SamplePlayer(player~, ..), _) => player.reset()
    (Adsr(env~, ..), _) => {
      self.update_envelope(sample_rate)
      env.reset()
    }
    (Biquad(cutoff~, q~, filter~, ..), Biquad(cutoff=hz, q=source_q, ..)) => {
      cutoff.val = @dsp.CutoffFrequency::or_abort(hz.val, sample_rate)
      q.val = @dsp.QFactor::or_abort(source_q.val)
      filter.reset()
    }
    (
      StereoBiquad(cutoff~, q~, left~, right~, ..),
      Biquad(cutoff=hz, q=source_q, ..),
    ) => {
      cutoff.val = @dsp.CutoffFrequency::or_abort(hz.val, sample_rate)
      q.val = @dsp.QFactor::or_abort(source_q.val)
      left.reset()
      right.reset()
    }
    (Biquad(_) | StereoBiquad(_), _) =>
      abort("a biquad compiled from another node kind")
    (Delay(delay_time~, feedback~, line~, ..), _) =>
      reset_delay_line(line, delay_time.val, feedback.val, sample_rate)
    (StereoDelay(delay_time~, feedback~, left~, right~, ..), _) => {
      reset_delay_line(left, delay_time.val, feedback.val, sample_rate)
      reset_delay_line(right, delay_time.val, feedback.val, sample_rate)
    }
    _ => ()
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
