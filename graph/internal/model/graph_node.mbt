///|
/// Every `NodeParam`, in declaration order.
pub let all_graph_params : FixedArray[NodeParam] = [
  Value,
  Gain,
  Position,
  Threshold,
  Q,
  Feedback,
  DelayTime,
  Attack,
  Hold,
  Decay,
  Sustain,
  Release,
  Sample,
  Pitch,
  Speed,
  Begin,
  End,
  VibratoDepth,
  VibratoRate,
]

///|
/// A graph node: its kind's inputs, each an `I`, and parameters. A node is a
/// value: `with_param` gives a node with one parameter changed.
pub(all) enum DspNode[I] {
  Constant(value~ : Double)
  Param(default~ : Double)
  /// An oscillator at the frequency, in Hz, that node `input` gives.
  Oscillator(input~ : I, waveform~ : Waveform, phase~ : I?, pitch_mod~ : I?)
  Noise(seed~ : UInt32)
  ExternalInput(channels~ : Channels)
  Adsr(attack~ : Double, decay~ : Double, sustain~ : Double, release~ : Double)
  /// A level that falls from 1, whatever the length of the note.
  Decay(time~ : Double)
  /// `@dsp.Shape`.
  Shape(
    attack~ : Double,
    hold~ : Double,
    decay~ : Double,
    sustain~ : Double,
    release~ : Double,
    ends_with_note~ : Bool,
  )
  /// A filter at the cutoff, in Hz, that node `cutoff` gives.
  Filter(input~ : I, mode~ : FilterMode, cutoff~ : I, q~ : Double)
  Delay(
    input~ : I,
    max_delay~ : Double,
    delay_time~ : Double,
    feedback~ : Double,
  )
  /// What `input` was as many seconds ago as `time` gives, up to `longest`.
  Ago(input~ : I, time~ : I, longest~ : Double)
  Gain(input~ : I, envelope~ : I?, amount~ : Double)
  Mul(left~ : I, right~ : I)
  Mix(left~ : I, right~ : I)
  Calculate(left~ : I, right~ : I, calculation~ : @dsp.Calculation)
  Clip(input~ : I, threshold~ : Double)
  /// `@dsp.Waveshaper`, with the amount that node `amount` gives.
  Waveshape(input~ : I, curve~ : @dsp.Curve, amount~ : I)
  /// `@dsp.SampleHold`, at the rate in Hz that node `rate` gives.
  SampleHold(input~ : I, rate~ : I)
  Output(input~ : I)
  Pan(input~ : I, position~ : Double)
  StereoMixDown(input~ : I)
  SamplePlayer(
    number~ : Double,
    pitch~ : Double,
    speed~ : Double,
    begin~ : Double,
    end~ : Double,
    loop_samples~ : Double,
    pitch_mod~ : I?,
  )
  /// Pitch vibrato LFO outputting the dimensionless pitch ratio `2^(depth * sin(phase) / 12)`.
  Vibrato(rate~ : Double, depth~ : Double)
}

///|
/// Authoring-structural Double equality for graph nodes: NaN equals NaN, so
/// every node equals itself, and +0.0 equals -0.0.
fn same_value(left : Double, right : Double) -> Bool {
  if left.is_nan() && right.is_nan() {
    true
  } else {
    left == right
  }
}

///|
/// Structural equality for authoring graph nodes.
pub impl[I : Eq] Eq for DspNode[I] with fn equal(self, other) {
  match (self, other) {
    (Constant(value~), Constant(value=other_value)) =>
      same_value(value, other_value)
    (Param(default~), Param(default=other_default)) =>
      same_value(default, other_default)
    (
      Oscillator(input~, waveform~, phase~, pitch_mod~),
      Oscillator(
        input=other_input,
        waveform=other_waveform,
        phase=other_phase,
        pitch_mod=other_pitch_mod,
      ),
    ) =>
      input == other_input &&
      waveform == other_waveform &&
      phase == other_phase &&
      pitch_mod == other_pitch_mod
    (Noise(seed~), Noise(seed=other_seed)) => seed == other_seed
    (ExternalInput(channels~), ExternalInput(channels=other_channels)) =>
      channels == other_channels
    (
      Adsr(attack~, decay~, sustain~, release~),
      Adsr(
        attack=other_attack,
        decay=other_decay,
        sustain=other_sustain,
        release=other_release,
      ),
    ) =>
      same_value(attack, other_attack) &&
      same_value(decay, other_decay) &&
      same_value(sustain, other_sustain) &&
      same_value(release, other_release)
    (Decay(time~), Decay(time=other_time)) => same_value(time, other_time)
    (
      Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~),
      Shape(
        attack=other_attack,
        hold=other_hold,
        decay=other_decay,
        sustain=other_sustain,
        release=other_release,
        ends_with_note=other_ends_with_note,
      ),
    ) =>
      ends_with_note == other_ends_with_note &&
      same_value(attack, other_attack) &&
      same_value(hold, other_hold) &&
      same_value(decay, other_decay) &&
      same_value(sustain, other_sustain) &&
      same_value(release, other_release)
    (
      Filter(input~, mode~, cutoff~, q~),
      Filter(input=other_input, mode=other_mode, cutoff=other_cutoff, q=other_q),
    ) =>
      input == other_input &&
      mode == other_mode &&
      cutoff == other_cutoff &&
      same_value(q, other_q)
    (
      Delay(input~, max_delay~, delay_time~, feedback~),
      Delay(
        input=other_input,
        max_delay=other_max_delay,
        delay_time=other_delay_time,
        feedback=other_feedback,
      ),
    ) =>
      input == other_input &&
      same_value(max_delay, other_max_delay) &&
      same_value(delay_time, other_delay_time) &&
      same_value(feedback, other_feedback)
    (
      Ago(input~, time~, longest~),
      Ago(input=other_input, time=other_time, longest=other_longest),
    ) =>
      input == other_input &&
      time == other_time &&
      same_value(longest, other_longest)
    (
      Gain(input~, envelope~, amount~),
      Gain(input=other_input, envelope=other_envelope, amount=other_amount),
    ) =>
      input == other_input &&
      envelope == other_envelope &&
      same_value(amount, other_amount)
    (Mul(left~, right~), Mul(left=other_left, right=other_right))
    | (Mix(left~, right~), Mix(left=other_left, right=other_right)) =>
      left == other_left && right == other_right
    (
      Clip(input~, threshold~),
      Clip(input=other_input, threshold=other_threshold),
    ) => input == other_input && same_value(threshold, other_threshold)
    (
      Waveshape(input~, curve~, amount~),
      Waveshape(input=other_input, curve=other_curve, amount=other_amount),
    ) => input == other_input && curve == other_curve && amount == other_amount
    (SampleHold(input~, rate~), SampleHold(input=other_input, rate=other_rate)) =>
      input == other_input && rate == other_rate
    (
      Calculate(left~, right~, calculation~),
      Calculate(
        left=other_left,
        right=other_right,
        calculation=other_calculation,
      ),
    ) =>
      left == other_left &&
      right == other_right &&
      calculation == other_calculation
    (Output(input~), Output(input=other_input))
    | (StereoMixDown(input~), StereoMixDown(input=other_input)) =>
      input == other_input
    (Pan(input~, position~), Pan(input=other_input, position=other_position)) =>
      input == other_input && same_value(position, other_position)
    (
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin~,
        end~,
        loop_samples~,
        pitch_mod~,
      ),
      SamplePlayer(
        number=other_number,
        pitch=other_pitch,
        speed=other_speed,
        begin=other_begin,
        end=other_end,
        loop_samples=other_loop_samples,
        pitch_mod=other_pitch_mod,
      ),
    ) =>
      same_value(number, other_number) &&
      same_value(pitch, other_pitch) &&
      same_value(speed, other_speed) &&
      same_value(begin, other_begin) &&
      same_value(end, other_end) &&
      same_value(loop_samples, other_loop_samples) &&
      pitch_mod == other_pitch_mod
    (Vibrato(rate~, depth~), Vibrato(rate=other_rate, depth=other_depth)) =>
      same_value(rate, other_rate) && same_value(depth, other_depth)
    _ => false
  }
}

///|
pub fn[I] DspNode::kind(self : DspNode[I]) -> NodeKind {
  match self {
    Constant(_) => Constant
    Param(_) => Param
    Oscillator(_) => Oscillator
    Noise(_) => Noise
    ExternalInput(_) => ExternalInput
    Adsr(_) => Adsr
    Decay(_) => Decay
    Shape(_) => Shape
    Filter(_) => Filter
    Delay(_) => Delay
    Ago(_) => Ago
    Gain(_) => Gain
    Mul(_) => Mul
    Mix(_) => Mix
    Calculate(_) => Calculate
    Clip(_) => Clip
    Waveshape(_) => Waveshape
    SampleHold(_) => SampleHold
    Output(_) => Output
    Pan(_) => Pan
    StereoMixDown(_) => StereoMixDown
    SamplePlayer(_) => SamplePlayer
    Vibrato(_) => Vibrato
  }
}

///|
/// The node's inputs, in input order.
pub fn[I] DspNode::inputs(self : DspNode[I]) -> Array[I] {
  let inputs = []
  self.each_input((_, input) => inputs.push(input))
  inputs
}

///|
/// Call `f` with each input's slot and input, in input order.
pub fn[I] DspNode::each_input(
  self : DspNode[I],
  f : (InputSlot, I) -> Unit,
) -> Unit {
  match self {
    Constant(_)
    | Param(_)
    | Noise(_)
    | ExternalInput(_)
    | Adsr(_)
    | Decay(_)
    | Shape(_) => ()
    Vibrato(_) => ()
    SamplePlayer(pitch_mod=Some(mod), ..) => f(Input0, mod)
    SamplePlayer(pitch_mod=None, ..) => ()
    Oscillator(input~, phase~, pitch_mod~, ..) => {
      f(Input0, input)
      if phase is Some(phase) {
        f(Input1, phase)
      }
      if pitch_mod is Some(mod) {
        f(Input2, mod)
      }
    }
    Gain(input~, envelope=second, ..) => {
      f(Input0, input)
      if second is Some(second) {
        f(Input1, second)
      }
    }
    Filter(input~, cutoff~, ..) => {
      f(Input0, input)
      f(Input1, cutoff)
    }
    Ago(input~, time~, ..) => {
      f(Input0, input)
      f(Input1, time)
    }
    Waveshape(input~, amount~, ..) => {
      f(Input0, input)
      f(Input1, amount)
    }
    SampleHold(input~, rate~) => {
      f(Input0, input)
      f(Input1, rate)
    }
    Mul(left~, right~) | Mix(left~, right~) | Calculate(left~, right~, ..) => {
      f(Input0, left)
      f(Input1, right)
    }
    Delay(input~, ..)
    | Clip(input~, ..)
    | Output(input~)
    | Pan(input~, ..)
    | StereoMixDown(input~) => f(Input0, input)
  }
}

///|
/// `node` reading input `f(input)` for each input, `f` applied in input
/// order.
pub fn[A, B] map_node_inputs(node : DspNode[A], f : (A) -> B) -> DspNode[B] {
  match node {
    Constant(value~) => Constant(value~)
    Param(default~) => Param(default~)
    Noise(seed~) => Noise(seed~)
    ExternalInput(channels~) => ExternalInput(channels~)
    Adsr(attack~, decay~, sustain~, release~) =>
      Adsr(attack~, decay~, sustain~, release~)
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
        number~,
        pitch~,
        speed~,
        begin~,
        end~,
        loop_samples~,
        pitch_mod=pitch_mod.map(f),
      )
    Vibrato(rate~, depth~) => Vibrato(rate~, depth~)
    Decay(time~) => Decay(time~)
    Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~) =>
      Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~)
    Filter(input~, mode~, cutoff~, q~) => {
      let input = f(input)
      Filter(input~, mode~, cutoff=f(cutoff), q~)
    }
    Oscillator(input~, waveform~, phase~, pitch_mod~) => {
      let input = f(input)
      let phase = phase.map(f)
      Oscillator(input~, waveform~, phase~, pitch_mod=pitch_mod.map(f))
    }
    Delay(input~, max_delay~, delay_time~, feedback~) =>
      Delay(input=f(input), max_delay~, delay_time~, feedback~)
    Ago(input~, time~, longest~) => {
      let input = f(input)
      Ago(input~, time=f(time), longest~)
    }
    Gain(input~, envelope~, amount~) => {
      let input = f(input)
      Gain(input~, envelope=envelope.map(f), amount~)
    }
    Mul(left~, right~) => {
      let left = f(left)
      Mul(left~, right=f(right))
    }
    Mix(left~, right~) => {
      let left = f(left)
      Mix(left~, right=f(right))
    }
    Calculate(left~, right~, calculation~) => {
      let left = f(left)
      Calculate(left~, right=f(right), calculation~)
    }
    Clip(input~, threshold~) => Clip(input=f(input), threshold~)
    Waveshape(input~, curve~, amount~) => {
      let input = f(input)
      Waveshape(input~, curve~, amount=f(amount))
    }
    SampleHold(input~, rate~) => {
      let input = f(input)
      SampleHold(input~, rate=f(rate))
    }
    Output(input~) => Output(input=f(input))
    Pan(input~, position~) => Pan(input=f(input), position~)
    StereoMixDown(input~) => StereoMixDown(input=f(input))
  }
}

///|
/// Create a constant-value node.
pub fn[I] DspNode::constant(value : Double) -> DspNode[I] {
  Constant(value~)
}

///|
pub fn[I] DspNode::param(default : Double) -> DspNode[I] {
  Param(default~)
}

///|
/// Create an oscillator node that reads its frequency from node `input` and,
/// when given, its phase offset from node `phase`.
pub fn[I] DspNode::oscillator(
  input : I,
  waveform : Waveform,
  phase? : I,
  pitch_mod? : I,
) -> DspNode[I] {
  Oscillator(input~, waveform~, phase~, pitch_mod~)
}

///|
/// Create a white-noise source node.
pub fn[I] DspNode::noise(seed : UInt32) -> DspNode[I] {
  Noise(seed~)
}

///|
/// Create a node that plays a recorded waveform from the compile context's
/// sample store (ADR-0026): sample `number`, a whole number from 0, at MIDI
/// `pitch`, times `speed`, from `begin` to `end` as fractions of the
/// waveform, each from 0 to 1. At the waveform's root pitch and speed 1 it
/// plays the waveform as recorded; a number the store has no waveform for
/// yet plays silence (ADR-0026 Decision 5).
pub fn[I] DspNode::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
  loop_samples~ : Double = 0.0,
  pitch_mod? : I,
) -> DspNode[I] {
  SamplePlayer(number~, pitch~, speed~, begin~, end~, loop_samples~, pitch_mod~)
}

///|
/// Create a pitch vibrato LFO node outputting the pitch ratio `2^(depth * sin(phase) / 12)`.
pub fn[I] DspNode::vibrato(
  rate~ : Double = @dsp.DEFAULT_VIBRATO_RATE,
  depth~ : Double = 0.0,
) -> DspNode[I] {
  Vibrato(rate~, depth~)
}

///|
/// Create an ADSR envelope source node; times are in seconds.
pub fn[I] DspNode::adsr(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> DspNode[I] {
  Adsr(attack~, decay~, sustain~, release~)
}

///|
/// Create a decay source node that falls 60 dB in `time` seconds.
pub fn[I] DspNode::decay(time~ : Double) -> DspNode[I] {
  Decay(time~)
}

///|
/// Create a node for `@dsp.Shape`; times are in seconds.
pub fn[I] DspNode::shape(
  attack~ : Double,
  hold~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
  ends_with_note~ : Bool,
) -> DspNode[I] {
  Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~)
}

///|
/// Create a filter node that reads its cutoff in Hz from node `cutoff`.
pub fn[I] DspNode::filter(
  input~ : I,
  mode~ : FilterMode,
  cutoff~ : I,
  q~ : Double,
) -> DspNode[I] {
  Filter(input~, mode~, cutoff~, q~)
}

///|
/// Create a fixed-delay node from one upstream node; times are in seconds.
pub fn[I] DspNode::delay(
  input~ : I,
  max_delay~ : Double,
  delay~ : Double = max_delay,
  feedback~ : Double = 0.0,
) -> DspNode[I] {
  Delay(input~, max_delay~, delay_time=delay, feedback~)
}

///|
/// Create a node that gives what node `input` was as many seconds ago as node
/// `time` says, at most `longest`.
pub fn[I] DspNode::ago(input~ : I, time~ : I, longest~ : Double) -> DspNode[I] {
  Ago(input~, time~, longest~)
}

///|
/// Create an in-place gain node from one upstream node.
pub fn[I] DspNode::gain(input : I, amount : Double) -> DspNode[I] {
  Gain(input~, envelope=None, amount~)
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
/// The output is: input_signal * envelope_buffer * amount.
pub fn[I] DspNode::envelope_gain(
  input~ : I,
  envelope~ : I,
  level~ : Double,
) -> DspNode[I] {
  Gain(input~, envelope=Some(envelope), amount=level)
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn[I] DspNode::mul(left : I, right : I) -> DspNode[I] {
  Mul(left~, right~)
}

///|
/// Create a mix node from two upstream nodes.
pub fn[I] DspNode::mix(left : I, right : I) -> DspNode[I] {
  Mix(left~, right~)
}

///|
/// Create a clip node from one upstream node.
pub fn[I] DspNode::clip(input : I, threshold : Double) -> DspNode[I] {
  Clip(input~, threshold~)
}

///|
/// Create a node that calculates of two upstream nodes sample by sample.
pub fn[I] DspNode::calculate(
  left : I,
  calculation : @dsp.Calculation,
  right : I,
) -> DspNode[I] {
  Calculate(left~, right~, calculation~)
}

///|
/// Create a node that bends the wave of node `input` by `curve`, by as much as node
/// `amount` gives.
pub fn[I] DspNode::waveshape(
  input : I,
  curve : @dsp.Curve,
  amount : I,
) -> DspNode[I] {
  Waveshape(input~, curve~, amount~)
}

///|
/// Create a node that takes node `input` as many times a second as node `rate` gives, and
/// holds each value.
pub fn[I] DspNode::sample_hold(input : I, rate : I) -> DspNode[I] {
  SampleHold(input~, rate~)
}

///|
/// Mark the final output node.
pub fn[I] DspNode::output(input : I) -> DspNode[I] {
  Output(input~)
}

///|
/// Create a pan node: one mono upstream node, panned to stereo.
pub fn[I] DspNode::pan(input : I, position : Double) -> DspNode[I] {
  Pan(input~, position~)
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node from one stereo
/// upstream node.
pub fn[I] DspNode::stereo_mixdown(input : I) -> DspNode[I] {
  StereoMixDown(input~)
}

///|
/// The most samples a delay node's line holds.
pub const MAX_DELAY_SAMPLES : Double = 16777216.0

///|
/// What a settable parameter accepts: the one statement of parameter
/// domains, in the parse rules of the `@dsp` types the graph compiles to. A
/// document admits a value in its domain at some sample rate
/// (`contains_at_some_rate`); a host's raw value is checked at the graph's
/// rate (`contains`).
#derive(Eq, Debug)
pub(all) enum ParamDomain {
  Finite
  FiniteSignal
  /// Pan position, from -1.0 to 1.0.
  PanPosition
  /// A sample player's loop length in samples.
  NonNegative
  /// Envelope stage times in seconds, of at most 2,147,483,647 samples at
  /// the sample rate.
  StageTime
  /// Times of a `Shape` in seconds, of which the longest never end.
  ShapeTime
  /// Envelope sustain.
  UnitInterval
  /// Clip threshold.
  Positive
  /// Filter Q.
  QFactor
  Feedback
  /// Delay time in seconds, up to the node's maximum delay, whose line holds
  /// at most `MAX_DELAY_SAMPLES` at the sample rate.
  DelayTime(Double)
  /// A sample player's sample number.
  SampleNumber
  /// Where a sample player's slice begins or ends.
  SliceFraction
}

///|
/// The value of `node`'s `param`, or `None` when the node has no such
/// parameter.
pub fn[I] param_value(node : DspNode[I], param : NodeParam) -> Double? {
  match (node, param) {
    (Constant(value~), Value) => Some(value)
    (Param(default~), Value) => Some(default)
    (Adsr(attack~, ..), Attack) => Some(attack)
    (Adsr(decay~, ..), Decay) => Some(decay)
    (Adsr(sustain~, ..), Sustain) => Some(sustain)
    (Adsr(release~, ..), Release) => Some(release)
    (Decay(time~), Decay) => Some(time)
    (Shape(attack~, ..), Attack) => Some(attack)
    (Shape(hold~, ..), Hold) => Some(hold)
    (Shape(decay~, ..), Decay) => Some(decay)
    (Shape(sustain~, ..), Sustain) => Some(sustain)
    (Shape(release~, ..), Release) => Some(release)
    (Filter(q~, ..), Q) => Some(q)
    (Delay(delay_time~, ..), DelayTime) => Some(delay_time)
    (Delay(feedback~, ..), Feedback) => Some(feedback)
    (Gain(amount~, ..), Gain) => Some(amount)
    (Clip(threshold~, ..), Threshold) => Some(threshold)
    (Pan(position~, ..), Position) => Some(position)
    (SamplePlayer(number~, ..), Sample) => Some(number)
    (SamplePlayer(pitch~, ..), Pitch) => Some(pitch)
    (SamplePlayer(speed~, ..), Speed) => Some(speed)
    (SamplePlayer(begin~, ..), Begin) => Some(begin)
    (SamplePlayer(end~, ..), End) => Some(end)
    (SamplePlayer(loop_samples~, ..), LoopSamples) => Some(loop_samples)
    (Vibrato(depth~, ..), VibratoDepth) => Some(depth)
    (Vibrato(rate~, ..), VibratoRate) => Some(rate)
    _ => None
  }
}

///|
/// `node` with `param`, a parameter it has, set to `value`.
pub fn[I] with_param(
  node : DspNode[I],
  param : NodeParam,
  value : Double,
) -> DspNode[I] {
  match (node, param) {
    (Constant(_), Value) => Constant(value~)
    (Param(_), Value) => Param(default=value)
    (Adsr(decay~, sustain~, release~, ..), Attack) =>
      Adsr(attack=value, decay~, sustain~, release~)
    (Adsr(attack~, sustain~, release~, ..), Decay) =>
      Adsr(attack~, decay=value, sustain~, release~)
    (Adsr(attack~, decay~, release~, ..), Sustain) =>
      Adsr(attack~, decay~, sustain=value, release~)
    (Adsr(attack~, decay~, sustain~, ..), Release) =>
      Adsr(attack~, decay~, sustain~, release=value)
    (Decay(_), Decay) => Decay(time=value)
    (Shape(hold~, decay~, sustain~, release~, ends_with_note~, ..), Attack) =>
      Shape(attack=value, hold~, decay~, sustain~, release~, ends_with_note~)
    (Shape(attack~, decay~, sustain~, release~, ends_with_note~, ..), Hold) =>
      Shape(attack~, hold=value, decay~, sustain~, release~, ends_with_note~)
    (Shape(attack~, hold~, sustain~, release~, ends_with_note~, ..), Decay) =>
      Shape(attack~, hold~, decay=value, sustain~, release~, ends_with_note~)
    (Shape(attack~, hold~, decay~, release~, ends_with_note~, ..), Sustain) =>
      Shape(attack~, hold~, decay~, sustain=value, release~, ends_with_note~)
    (Shape(attack~, hold~, decay~, sustain~, ends_with_note~, ..), Release) =>
      Shape(attack~, hold~, decay~, sustain~, release=value, ends_with_note~)
    (Filter(input~, mode~, cutoff~, ..), Q) =>
      Filter(input~, mode~, cutoff~, q=value)
    (Delay(input~, max_delay~, feedback~, ..), DelayTime) =>
      Delay(input~, max_delay~, delay_time=value, feedback~)
    (Delay(input~, max_delay~, delay_time~, ..), Feedback) =>
      Delay(input~, max_delay~, delay_time~, feedback=value)
    (Gain(input~, envelope~, ..), Gain) => Gain(input~, envelope~, amount=value)
    (Clip(input~, ..), Threshold) => Clip(input~, threshold=value)
    (Pan(input~, ..), Position) => Pan(input~, position=value)
    (
      SamplePlayer(pitch~, speed~, begin~, end~, loop_samples~, pitch_mod~, ..),
      Sample,
    ) =>
      SamplePlayer(
        number=value,
        pitch~,
        speed~,
        begin~,
        end~,
        loop_samples~,
        pitch_mod~,
      )
    (
      SamplePlayer(number~, speed~, begin~, end~, loop_samples~, pitch_mod~, ..),
      Pitch,
    ) =>
      SamplePlayer(
        number~,
        pitch=value,
        speed~,
        begin~,
        end~,
        loop_samples~,
        pitch_mod~,
      )
    (
      SamplePlayer(number~, pitch~, begin~, end~, loop_samples~, pitch_mod~, ..),
      Speed,
    ) =>
      SamplePlayer(
        number~,
        pitch~,
        speed=value,
        begin~,
        end~,
        loop_samples~,
        pitch_mod~,
      )
    (
      SamplePlayer(number~, pitch~, speed~, end~, loop_samples~, pitch_mod~, ..),
      Begin,
    ) =>
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin=value,
        end~,
        loop_samples~,
        pitch_mod~,
      )
    (
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin~,
        loop_samples~,
        pitch_mod~,
        ..
      ),
      End,
    ) =>
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin~,
        end=value,
        loop_samples~,
        pitch_mod~,
      )
    (
      SamplePlayer(number~, pitch~, speed~, begin~, end~, pitch_mod~, ..),
      LoopSamples,
    ) =>
      SamplePlayer(
        number~,
        pitch~,
        speed~,
        begin~,
        end~,
        loop_samples=value,
        pitch_mod~,
      )
    (Vibrato(rate~, ..), VibratoDepth) => Vibrato(rate~, depth=value)
    (Vibrato(depth~, ..), VibratoRate) => Vibrato(rate=value, depth~)
    _ => abort("a parameter its node does not have")
  }
}

///|
/// The domain of `node`'s `param`, or `None` when the param is not settable.
pub fn[I] param_domain(node : DspNode[I], param : NodeParam) -> ParamDomain? {
  guard param_value(node, param) is Some(_) else { return None }
  Some(
    match param {
      Value | Pitch | Speed => Finite
      Gain => FiniteSignal
      Sample => ParamDomain::SampleNumber
      Begin | End => ParamDomain::SliceFraction
      Position => PanPosition
      Hold | Decay | Release if node is Shape(_) => ParamDomain::ShapeTime
      Attack | Hold | Decay | Release => ParamDomain::StageTime
      LoopSamples | VibratoDepth => NonNegative
      Sustain => UnitInterval
      Threshold | VibratoRate => Positive
      Q => ParamDomain::QFactor
      Feedback => ParamDomain::Feedback
      DelayTime => {
        guard node is Delay(max_delay~, ..) else { return None }
        ParamDomain::DelayTime(max_delay)
      }
    },
  )
}

///|
/// The first of `node`'s settable parameters outside its domain at every
/// sample rate, with its value.
pub fn[I] invalid_param(node : DspNode[I]) -> (NodeParam, Double)? {
  for param in all_graph_params {
    guard param_domain(node, param) is Some(domain) &&
      param_value(node, param) is Some(value) else {
      continue
    }
    guard domain.contains_at_some_rate(value) else {
      return Some((param, value))
    }
  }
  match node {
    Ago(longest~, ..) if !longest_domain(longest).contains_at_some_rate(longest) =>
      Some((DelayTime, longest))
    _ => None
  }
}

///|
/// What the longest time of an `Ago` can be: that of a delay.
fn longest_domain(longest : Double) -> ParamDomain {
  ParamDomain::DelayTime(longest)
}

///|
/// The first value of `node` that is outside its domain at `sample_rate`, of those
/// that are in it at some rate.
pub fn[I] invalid_param_at(
  node : DspNode[I],
  sample_rate : @dsp.SampleRate,
) -> (NodeParam, Double)? {
  for param in all_graph_params {
    guard param_domain(node, param) is Some(domain) &&
      param_value(node, param) is Some(value) else {
      continue
    }
    guard domain.admits_at(value, sample_rate) else {
      return Some((param, value))
    }
  }
  match node {
    Ago(longest~, ..) if !longest_domain(longest).admits_at(
        longest, sample_rate,
      ) => Some((DelayTime, longest))
    _ => None
  }
}

///|
/// Whether `value` lies in the domain at some sample rate.
pub fn ParamDomain::contains_at_some_rate(
  self : ParamDomain,
  value : Double,
) -> Bool {
  match self {
    Finite => @dsp.is_finite(value)
    FiniteSignal => @dsp.is_finite(Float::from_double(value).to_double())
    PanPosition => @dsp.PanPosition::is_valid(value)
    NonNegative => @dsp.is_finite(value) && value >= 0.0
    StageTime => @dsp.StageTime::is_valid_at_some_rate(value)
    ShapeTime => @dsp.ShapeTime::is_valid(value)
    UnitInterval => @dsp.SustainLevel::is_valid(value)
    Positive => @dsp.is_finite_positive(Float::from_double(value).to_double())
    QFactor => @dsp.QFactor::is_valid(value)
    SampleNumber => @dsp.SampleNumber::is_valid(value)
    SliceFraction => @dsp.SliceFraction::is_valid(value)
    Feedback => @dsp.FeedbackAmount::is_valid(value)
    DelayTime(max) =>
      @dsp.is_finite_positive(max) && value >= 0.0 && value <= max
  }
}

///|
/// Whether `value`, in the domain at some sample rate, lies in it at
/// `sample_rate`.
pub fn ParamDomain::admits_at(
  self : ParamDomain,
  value : Double,
  sample_rate : @dsp.SampleRate,
) -> Bool {
  match self {
    StageTime => @dsp.StageTime::is_valid(value, sample_rate)
    DelayTime(max) => (max * sample_rate.hz).round() <= MAX_DELAY_SAMPLES
    _ => true
  }
}

///|
/// Whether `value` lies in the domain at `sample_rate`.
pub fn ParamDomain::contains(
  self : ParamDomain,
  value : Double,
  sample_rate : @dsp.SampleRate,
) -> Bool {
  self.contains_at_some_rate(value) && self.admits_at(value, sample_rate)
}

///|
/// A settable parameter of a live node, resolved once against an analyzed
/// template: the node's position after optimization and its name, param and
/// domain. Every graph compiled from that template has it, so writing to one
/// cannot fail.
#derive(Debug, Eq)
pub(all) struct ParamTarget {
  live : Int32
  node : Int32
  param : NodeParam
  domain : ParamDomain
}

///|
/// Mark node `start` of `nodes` and every node it reads, directly or not,
/// in `reachable`.
pub fn mark_reachable(
  nodes : Array[DspNode[Int32]],
  reachable : FixedArray[Bool],
  start : Int32,
) -> Unit {
  let stack : Array[Int32] = [start]
  while stack.pop() is Some(index) {
    if reachable[index] {
      continue
    }
    reachable[index] = true
    nodes[index].each_input((_, input) => stack.push(input))
  }
}

///|
/// Statically classify the evaluation rate of each node in `nodes`.
/// Nodes participating in a feedback cycle (reading an input at index >= self)
/// or driven by time-varying generators (`Oscillator`, `Noise`, `Adsr`, `Decay`,
/// `Shape`, `SamplePlayer`, `Filter`, `Delay`, `Ago`, `Waveshape`, `SampleHold`) are
/// `AudioRate`; `Param` is `ControlRate`;
/// `Constant` is `Constant`; stateless combinators inherit the join of their
/// inputs' rates.
pub fn classify_rates(
  nodes : FixedArray[DspNode[Int32]],
) -> FixedArray[SignalRate] {
  let count = nodes.length()
  let rates = FixedArray::make(count, SignalRate::AudioRate)
  let marks = FixedArray::make(count, 0)
  fn eval(index : Int32) -> SignalRate {
    match marks[index] {
      0 => ()
      1 => return AudioRate
      _ => return rates[index]
    }
    marks[index] = 1
    let rate = match nodes[index] {
      Constant(_) => SignalRate::Constant
      Param(_) => SignalRate::ControlRate
      Oscillator(_)
      | Noise(_)
      | ExternalInput(_)
      | Adsr(_)
      | Decay(_)
      | Shape(_)
      | SamplePlayer(_)
      | Filter(_)
      | Delay(_)
      | Ago(_)
      | Waveshape(_)
      | SampleHold(_)
      | Vibrato(_) => SignalRate::AudioRate
      Gain(input~, envelope=None, ..)
      | Clip(input~, ..)
      | Pan(input~, ..)
      | StereoMixDown(input~)
      | Output(input~) => eval(input)
      Gain(input~, envelope=Some(env), ..) => eval(input).join(eval(env))
      Mul(left~, right~) | Mix(left~, right~) | Calculate(left~, right~, ..) =>
        eval(left).join(eval(right))
    }
    rates[index] = rate
    marks[index] = 2
    rate
  }
  for i in 0..<count {
    ignore(eval(i))
  }
  rates
}

///|
pub fn[I] DspNode::external_input(channels~ : Channels = Mono) -> DspNode[I] {
  ExternalInput(channels~)
}
