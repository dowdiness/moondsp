///|
/// A processor starts with identical histories. Once stereo input can
/// make them diverge, even a mono input can produce stereo until reset.
priv enum ChannelHistory {
  Shared
  Independent
}

///|
/// Resolved pitch-modulation input for an oscillator or sample player.
/// When fed directly by a `Vibrato` node, keeps a direct handle so unity
/// blocks (`depth == 0`) can bypass modulation without array lookups.
priv struct PitchMod {
  lane : Int32
  vibrato : @dsp.Vibrato?
}

///|
fn PitchMod::is_unity(self : PitchMod) -> Bool {
  self.vibrato is Some(v) && v.is_unity()
}

///|
fn resolve_pitch_mod(
  mod_node : Int32?,
  lane : Int32,
  compiled : Array[CompiledNode],
) -> PitchMod? {
  mod_node.map(id => {
    let vibrato = if id < compiled.length() && compiled[id] is Vibrato(vibrato~) {
      Some(vibrato)
    } else {
      None
    }
    { lane, vibrato, }
  })
}

///|
/// A node's runtime state. Its parameters are fields of its own, which
/// `assign` writes and `reset` restores from the values it was compiled with.
/// Each input is the input's first lane; a node of `channels` reads and
/// writes that many lanes from its input's and its own first lane.
priv enum CompiledNode {
  Constant(mut value~ : Float)
  Param(mut value~ : Double)
  /// A parameter that does not go to its new value in a step.
  GlidingParam(glide~ : Glide)
  /// An oscillator whose frequency is a block-rate signal, a constant, a
  /// parameter or a control-rate node: its step is prepared at the block's
  /// first sample and kept in `step`, with `sounding` false while the
  /// frequency is not finite.
  ControlFrequencyOscillator(
    input~ : Int32,
    freq_node~ : Int32,
    phase~ : Int32?,
    feedback~ : Int32?,
    pitch_mod~ : PitchMod?,
    mut step~ : @dsp.PhaseStep,
    mut base_turns~ : Float,
    mut sounding~ : Bool,
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  /// An oscillator whose frequency is an audio-rate signal, converted to a
  /// step every sample in `Float`, with `period` the sample period.
  SignalFrequencyOscillator(
    input~ : Int32,
    phase~ : Int32?,
    feedback~ : Int32?,
    pitch_mod~ : PitchMod?,
    period~ : Float,
    waveform~ : @dsp.Waveform,
    osc~ : Oscillator,
  )
  Noise(noise~ : Noise, seed~ : UInt32)
  ExternalInput(channels~ : Channels, left~ : AudioBuffer, right~ : AudioBuffer)
  SamplePlayer(
    output~ : @dsp.StereoBuffer,
    mut number~ : @dsp.SampleNumber,
    mut pitch~ : Double,
    mut speed~ : Double,
    mut begin~ : @dsp.SliceFraction,
    mut end~ : @dsp.SliceFraction,
    mut loop_samples~ : Double,
    pitch_mod~ : PitchMod?,
    player~ : @dsp.SamplePlayer,
  )
  Vibrato(vibrato~ : @dsp.Vibrato)
  Adsr(env~ : Adsr)
  Shape(shape~ : @dsp.Shape)
  /// One filter per channel.
  Filter(
    input~ : Int32,
    cutoff~ : Int32,
    sample_rate~ : @dsp.SampleRate,
    mode~ : @dsp.FilterMode,
    channels~ : Channels,
    mut history~ : ChannelHistory,
    filters~ : FixedArray[@dsp.Svf],
  )
  /// One line per channel.
  Delay(
    input~ : Int32,
    channels~ : Channels,
    mut history~ : ChannelHistory,
    lines~ : FixedArray[DelayLine],
  )
  /// In a loop, what it reads is computed after it.
  Ago(
    input~ : Int32,
    time~ : Int32,
    loops~ : Bool,
    sets_times~ : Bool,
    ago~ : @dsp.Ago,
  )
  Comb(
    input~ : Int32,
    pitch~ : Int32,
    decay~ : Int32,
    damp~ : Int32,
    comb~ : @dsp.Comb,
  )
  Gain(input~ : Int32, mut amount~ : Float)
  EnvelopeGain(input~ : Int32, envelope~ : Int32, mut amount~ : Float)
  Mix(left~ : Int32, right~ : Int32, channels~ : Channels)
  Calculate(left~ : Int32, right~ : Int32, calculation~ : @dsp.Calculation)
  Clip(input~ : Int32, mut threshold~ : Float)
  Waveshape(input~ : Int32, amount~ : Int32, shaper~ : @dsp.Waveshaper)
  SampleHold(input~ : Int32, rate~ : Int32, holder~ : @dsp.SampleHold)
  Output(input~ : Int32, channels~ : Channels)
  Pan(input~ : Int32, mut gains~ : @dsp.StereoGains)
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
  rates : FixedArray[SignalRate],
  lanes : FixedArray[Int32],
  compiled : Array[CompiledNode],
  buffers : FixedArray[AudioBuffer],
  out : Int32,
  samples : @dsp.SampleStore,
  sample_rate : @dsp.SampleRate,
  ext_left : AudioBuffer,
  ext_right : AudioBuffer,
  block_size : Int32,
  glide : Double?,
  loops~ : Bool,
  runs~ : Bool,
  can_grow~ : Bool,
) -> CompiledNode {
  let width = channels.width()
  match node {
    Constant(value~) => Constant(value=Float::from_double(value))
    Param(default~) =>
      match glide {
        Some(longest) =>
          GlidingParam(glide=Glide(default, block_size, longest~))
        None => Param(value=default)
      }
    Ago(longest~, ..) =>
      Ago(
        input=lanes[0],
        time=lanes[1],
        loops~,
        sets_times=!(loops && runs),
        ago=@dsp.Ago(
          longest_s=longest,
          turns=match loops {
            false => NoLoop
            true if can_grow => CanGrow
            true => Weaker
          },
          block_size~,
          sample_rate~,
        ),
      )
    Oscillator(input~, waveform~, phase~, feedback~, pitch_mod~) => {
      let pitch_mod = resolve_pitch_mod(pitch_mod, lanes[2], compiled)
      let feedback = feedback.map(_ => lanes[3])
      if rates[input] is AudioRate {
        SignalFrequencyOscillator(
          input=lanes[0],
          phase=phase.map(_ => lanes[1]),
          feedback~,
          pitch_mod~,
          period=Float::from_double(1.0 / sample_rate.hz),
          waveform~,
          osc=Oscillator(),
        )
      } else {
        ControlFrequencyOscillator(
          input=lanes[0],
          freq_node=input,
          phase=phase.map(_ => lanes[1]),
          feedback~,
          pitch_mod~,
          step=@dsp.PhaseStep::from_float_turns(0.0),
          base_turns=0.0,
          sounding=false,
          waveform~,
          osc=Oscillator(),
        )
      }
    }
    Noise(seed~) => Noise(noise=Noise(seed), seed~)
    ExternalInput(channels~) =>
      ExternalInput(channels~, left=ext_left, right=ext_right)
    SamplePlayer(
      number~,
      pitch~,
      speed~,
      begin~,
      end~,
      loop_samples~,
      pitch_mod~,
    ) =>
      SamplePlayer(
        output=try! @dsp.StereoBuffer(left=buffers[out], right=buffers[out + 1]),
        number=@dsp.SampleNumber::assume_valid(number),
        pitch~,
        speed~,
        begin=@dsp.SliceFraction::assume_valid(begin),
        end=@dsp.SliceFraction::assume_valid(end),
        loop_samples~,
        pitch_mod=resolve_pitch_mod(pitch_mod, lanes[0], compiled),
        player=@dsp.SamplePlayer(samples),
      )
    Vibrato(rate~, depth~) =>
      Vibrato(
        vibrato=@dsp.Vibrato(rate_hz=rate, depth_semitones=depth, sample_rate~),
      )
    Adsr(attack~, decay~, sustain~, release~) =>
      Adsr(
        env=@dsp.Adsr::Adsr(
          attack=@dsp.StageTime::assume_valid_seconds(attack, sample_rate),
          decay=@dsp.StageTime::assume_valid_seconds(decay, sample_rate),
          sustain=@dsp.SustainLevel::assume_valid(sustain),
          release=@dsp.StageTime::assume_valid_seconds(release, sample_rate),
        ),
      )
    Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~) => {
      let time = seconds => {
        @dsp.ShapeTime::assume_valid_seconds(seconds, sample_rate)
      }
      Shape(
        shape=@dsp.Shape(
          attack=@dsp.StageTime::assume_valid_seconds(attack, sample_rate),
          hold=time(hold),
          decay=time(decay),
          sustain=@dsp.SustainLevel::assume_valid(sustain),
          release=time(release),
          ends_with_note~,
          sample_rate~,
        ),
      )
    }
    Filter(mode~, q~, ..) => {
      let q = @dsp.QFactor::assume_valid(q)
      Filter(
        input=lanes[0],
        cutoff=lanes[1],
        sample_rate~,
        mode~,
        channels~,
        history=Shared,
        filters=FixedArray::makei(width, _ => @dsp.Svf(q~)),
      )
    }
    Delay(max_delay~, delay_time~, feedback~, ..) =>
      Delay(
        input=lanes[0],
        channels~,
        history=Shared,
        lines=FixedArray::makei(width, _ => {
          delay_line(max_delay, delay_time, feedback, sample_rate)
        }),
      )
    Gain(envelope=Some(_), amount~, ..) =>
      EnvelopeGain(
        input=lanes[0],
        envelope=lanes[1],
        amount=Float::from_double(amount),
      )
    Gain(envelope=None, amount~, ..) =>
      Gain(input=lanes[0], amount=Float::from_double(amount))
    Mix(_) => Mix(left=lanes[0], right=lanes[1], channels~)
    Calculate(calculation~, ..) =>
      Calculate(left=lanes[0], right=lanes[1], calculation~)
    Clip(threshold~, ..) =>
      Clip(input=lanes[0], threshold=Float::from_double(threshold))
    Waveshape(curve~, ..) =>
      Waveshape(input=lanes[0], amount=lanes[1], shaper=@dsp.Waveshaper(curve))
    Comb(_) =>
      Comb(
        input=lanes[0],
        pitch=lanes[1],
        decay=lanes[2],
        damp=lanes[3],
        comb=@dsp.Comb(sample_rate),
      )
    SampleHold(_) =>
      SampleHold(
        input=lanes[0],
        rate=lanes[1],
        holder=@dsp.SampleHold(sample_rate),
      )
    Output(_) => Output(input=lanes[0], channels~)
    Pan(position~, ..) =>
      Pan(
        input=lanes[0],
        gains=@dsp.PanPosition::assume_valid(position).gains(),
      )
    StereoMixDown(_) => StereoMixDown(input=lanes[0])
  }
}

///|
/// The whole number of samples nearest `seconds` at `sample_rate`.
fn seconds_to_samples(seconds : Double, sample_rate : @dsp.SampleRate) -> Int32 {
  (seconds * sample_rate.hz).round().to_int()
}

///|
/// The delay of `seconds`, in its domain, for `line` at `sample_rate`.
fn delay_samples(
  line : DelayLine,
  seconds : Double,
  sample_rate : @dsp.SampleRate,
) -> @dsp.DelaySamples {
  @dsp.DelaySamples::assume_valid(
    samples=seconds_to_samples(seconds, sample_rate),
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
    @dsp.DelaySamples::assume_valid(
      samples=seconds_to_samples(delay_time, sample_rate),
      capacity~,
    ),
    feedback=@dsp.FeedbackAmount::assume_valid(feedback),
  )
}

///|
/// Set `param` to `value`, which lies in its domain at the graph's
/// `sample_rate`, with the state derived from it. Allocates nothing.
fn CompiledNode::assign(
  self : CompiledNode,
  param : NodeParam,
  value : Double,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  match (self, param) {
    (Constant(_) as node, Value) => node.value = Float::from_double(value)
    (Param(_) as node, Value) => node.value = value
    (GlidingParam(glide~), Value) => glide.set(value)
    (SamplePlayer(_) as node, Sample) =>
      node.number = @dsp.SampleNumber::assume_valid(value)
    (SamplePlayer(_) as node, Pitch) => node.pitch = value
    (SamplePlayer(_) as node, Speed) => node.speed = value
    (SamplePlayer(_) as node, Begin) =>
      node.begin = @dsp.SliceFraction::assume_valid(value)
    (SamplePlayer(_) as node, End) =>
      node.end = @dsp.SliceFraction::assume_valid(value)
    (SamplePlayer(_) as node, LoopSamples) => node.loop_samples = value
    (Vibrato(vibrato~), VibratoDepth) => vibrato.set_depth(value)
    (Vibrato(vibrato~), VibratoRate) => vibrato.set_rate(value, sample_rate)
    (Adsr(env~), Attack) =>
      env.set_attack(@dsp.StageTime::assume_valid_seconds(value, sample_rate))
    (Adsr(env~), Decay) =>
      env.set_decay(@dsp.StageTime::assume_valid_seconds(value, sample_rate))
    (Adsr(env~), Sustain) =>
      env.set_sustain(@dsp.SustainLevel::assume_valid(value))
    (Adsr(env~), Release) =>
      env.set_release(@dsp.StageTime::assume_valid_seconds(value, sample_rate))
    (Shape(shape~), Attack) =>
      shape.set_attack(@dsp.StageTime::assume_valid_seconds(value, sample_rate))
    (Shape(shape~), Hold) =>
      shape.set_hold(@dsp.ShapeTime::assume_valid_seconds(value, sample_rate))
    (Shape(shape~), Decay) =>
      shape.set_decay(@dsp.ShapeTime::assume_valid_seconds(value, sample_rate))
    (Shape(shape~), Sustain) =>
      shape.set_sustain(@dsp.SustainLevel::assume_valid(value))
    (Shape(shape~), Release) =>
      shape.set_release(
        @dsp.ShapeTime::assume_valid_seconds(value, sample_rate),
      )
    (Filter(channels~, filters~, ..), Q) => {
      let q = @dsp.QFactor::assume_valid(value)
      filters[0].set_q(q)
      if channels is Stereo {
        filters[1].set_q(q)
      }
    }
    (Delay(channels~, lines~, ..), Feedback) => {
      let feedback = @dsp.FeedbackAmount::assume_valid(value)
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
    (Gain(_) as node, Gain) => node.amount = Float::from_double(value)
    (EnvelopeGain(_) as node, Gain) => node.amount = Float::from_double(value)
    (Clip(_) as node, Threshold) => node.threshold = Float::from_double(value)
    (Pan(_) as node, Position) =>
      node.gains = @dsp.PanPosition::assume_valid(value).gains()
    _ => abort("a parameter its node does not have")
  }
}

///|
/// Each compiled node's settable parameters and the values it was compiled
/// with, flattened in node order: node `k`'s are those at
/// `[from[k], from[k + 1])`.
priv struct InitialParams {
  params : FixedArray[NodeParam]
  values : FixedArray[Double]
  from : FixedArray[Int32]
}

///|
fn InitialParams::InitialParams(
  nodes : FixedArray[DspNode[Int32]],
) -> InitialParams {
  let params : Array[NodeParam] = []
  let values : Array[Double] = []
  let from = FixedArray::make(nodes.length() + 1, 0)
  for k, node in nodes {
    for param in @model.all_graph_params {
      if @model.param_value(node, param) is Some(value) {
        params.push(param)
        values.push(value)
      }
    }
    from[k + 1] = params.length()
  }
  {
    params: FixedArray::from_array(params),
    values: FixedArray::from_array(values),
    from,
  }
}

///|
/// Restore the parameters `initial` holds for node `index`, which this is,
/// at the graph's `sample_rate` and clear the running state. Allocates
/// nothing.
fn CompiledNode::reset(
  self : CompiledNode,
  initial : InitialParams,
  index : Int32,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  for at in initial.from[index]..<initial.from[index + 1] {
    self.assign(initial.params[at], initial.values[at], sample_rate)
  }
  match self {
    ControlFrequencyOscillator(osc~, ..)
    | SignalFrequencyOscillator(osc~, ..) => osc.reset()
    Noise(noise~, seed~) => noise.reset(seed)
    SamplePlayer(player~, ..) => player.reset()
    Vibrato(vibrato~) => vibrato.reset()
    Adsr(env~) => env.reset()
    Shape(shape~) => shape.reset()
    GlidingParam(glide~) => glide.arrive()
    Ago(ago~, ..) => ago.reset()
    Waveshape(shaper~, ..) => shaper.reset()
    Comb(comb~, ..) => comb.reset()
    SampleHold(holder~, ..) => holder.reset()
    Filter(filters~, ..) as node => {
      // The right filter takes the left one's state when it starts.
      node.history = Shared
      filters[0].reset()
    }
    Delay(channels~, lines~, ..) as node => {
      node.history = Shared
      lines[0].reset()
      if channels is Stereo {
        lines[1].reset()
      }
    }
    Constant(_)
    | Param(_)
    | Gain(_)
    | EnvelopeGain(_)
    | Mix(_)
    | Calculate(_)
    | Clip(_)
    | Output(_)
    | Pan(_)
    | StereoMixDown(_)
    | ExternalInput(_) => ()
  }
}
