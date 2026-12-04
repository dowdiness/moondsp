///|
#derive(Eq, Debug)
pub(all) enum DspNodeKind {
  Constant
  Oscillator
  Noise
  Adsr
  Biquad
  Delay
  Gain
  Mul
  Mix
  Clip
  Output
  Pan
  StereoMixDown
  SamplePlayer
}

///|
pub extend DspNodeKind with Eq::{not_equal, equal}

///|
pub extend DspNodeKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) enum Channels {
  Mono
  Stereo
}

///|
pub extend Channels with Eq::{not_equal, equal}

///|
pub extend Channels with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The number of lanes a signal of this channel count fills.
pub fn Channels::width(self : Channels) -> Int32 {
  match self {
    Mono => 1
    Stereo => 2
  }
}

///|
/// Input slot selector for fixed-length topology rewiring.
#derive(Eq, Debug)
pub(all) enum GraphTopologyInputSlot {
  Input0
  Input1
}

///|
pub extend GraphTopologyInputSlot with Eq::{not_equal, equal}

///|
pub extend GraphTopologyInputSlot with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Runtime-updatable numeric graph parameters, named by what they set.
#derive(Eq, Debug)
pub(all) enum GraphParam {
  Value
  Frequency
  Amount
  Position
  Threshold
  Cutoff
  Q
  Feedback
  DelayTime
  Attack
  Decay
  Sustain
  Release
  Number
  Pitch
  Speed
  Begin
  End
}

///|
pub extend GraphParam with Eq::{not_equal, equal}

///|
pub extend GraphParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphParam with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphParam with Show::{to_string, output}

///|
/// Every `GraphParam`, in declaration order.
pub let all_graph_params : FixedArray[GraphParam] = [
  Value,
  Frequency,
  Amount,
  Position,
  Threshold,
  Cutoff,
  Q,
  Feedback,
  DelayTime,
  Attack,
  Decay,
  Sustain,
  Release,
  Number,
  Pitch,
  Speed,
  Begin,
  End,
]

///|
pub const NYQUIST_RATIO : Double = 0.5

///|
/// A graph node: its kind's inputs, as authoring positions, and parameters.
/// A node is a value: `with_param` gives a node with one parameter changed.
pub(all) enum DspNode {
  Constant(value~ : Double)
  Oscillator(waveform~ : Waveform, frequency~ : Double)
  OscillatorFrom(input~ : Int32, waveform~ : Waveform)
  Noise(seed~ : UInt32)
  Adsr(attack~ : Double, decay~ : Double, sustain~ : Double, release~ : Double)
  Biquad(input~ : Int32, mode~ : BiquadMode, cutoff~ : Double, q~ : Double)
  Delay(
    input~ : Int32,
    max_delay~ : Double,
    delay_time~ : Double,
    feedback~ : Double,
  )
  Gain(input~ : Int32, envelope~ : Int32?, amount~ : Double)
  Mul(left~ : Int32, right~ : Int32)
  Mix(left~ : Int32, right~ : Int32)
  Clip(input~ : Int32, threshold~ : Double)
  Output(input~ : Int32)
  Pan(input~ : Int32, position~ : Double)
  StereoMixDown(input~ : Int32)
  SamplePlayer(
    number~ : Double,
    pitch~ : Double,
    speed~ : Double,
    begin~ : Double,
    end~ : Double,
  )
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
pub impl Eq for DspNode with fn equal(self, other) {
  match (self, other) {
    (Constant(value~), Constant(value=other_value)) =>
      same_value(value, other_value)
    (
      Oscillator(waveform~, frequency~),
      Oscillator(waveform=other_waveform, frequency=other_frequency),
    ) => waveform == other_waveform && same_value(frequency, other_frequency)
    (
      OscillatorFrom(input~, waveform~),
      OscillatorFrom(input=other_input, waveform=other_waveform),
    ) => input == other_input && waveform == other_waveform
    (Noise(seed~), Noise(seed=other_seed)) => seed == other_seed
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
    (
      Biquad(input~, mode~, cutoff~, q~),
      Biquad(input=other_input, mode=other_mode, cutoff=other_cutoff, q=other_q),
    ) =>
      input == other_input &&
      mode == other_mode &&
      same_value(cutoff, other_cutoff) &&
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
    (Output(input~), Output(input=other_input))
    | (StereoMixDown(input~), StereoMixDown(input=other_input)) =>
      input == other_input
    (Pan(input~, position~), Pan(input=other_input, position=other_position)) =>
      input == other_input && same_value(position, other_position)
    (
      SamplePlayer(number~, pitch~, speed~, begin~, end~),
      SamplePlayer(
        number=other_number,
        pitch=other_pitch,
        speed=other_speed,
        begin=other_begin,
        end=other_end,
      ),
    ) =>
      same_value(number, other_number) &&
      same_value(pitch, other_pitch) &&
      same_value(speed, other_speed) &&
      same_value(begin, other_begin) &&
      same_value(end, other_end)
    _ => false
  }
}

///|
pub extend DspNode with Eq::{not_equal, equal}

///|
pub fn DspNode::kind(self : DspNode) -> DspNodeKind {
  match self {
    Constant(_) => Constant
    Oscillator(_) | OscillatorFrom(_) => Oscillator
    Noise(_) => Noise
    Adsr(_) => Adsr
    Biquad(_) => Biquad
    Delay(_) => Delay
    Gain(_) => Gain
    Mul(_) => Mul
    Mix(_) => Mix
    Clip(_) => Clip
    Output(_) => Output
    Pan(_) => Pan
    StereoMixDown(_) => StereoMixDown
    SamplePlayer(_) => SamplePlayer
  }
}

///|
/// The node's inputs, in input order.
pub fn DspNode::inputs(self : DspNode) -> Array[Int32] {
  match self {
    Constant(_) | Noise(_) | Adsr(_) | SamplePlayer(_) => []
    Oscillator(_) => []
    OscillatorFrom(input~, ..) => [input]
    Gain(input~, envelope~, ..) =>
      match envelope {
        Some(envelope) => [input, envelope]
        None => [input]
      }
    Mul(left~, right~) | Mix(left~, right~) => [left, right]
    Biquad(input~, ..)
    | Delay(input~, ..)
    | Clip(input~, ..)
    | Output(input~)
    | Pan(input~, ..)
    | StereoMixDown(input~) => [input]
  }
}

///|
/// `node` reading input `f(input)` for each input, `f` applied in input
/// order.
pub fn map_node_inputs(node : DspNode, f : (Int32) -> Int32) -> DspNode {
  match node {
    Constant(_) | Oscillator(_) | Noise(_) | Adsr(_) | SamplePlayer(_) => node
    OscillatorFrom(input~, waveform~) =>
      OscillatorFrom(input=f(input), waveform~)
    Biquad(input~, mode~, cutoff~, q~) =>
      Biquad(input=f(input), mode~, cutoff~, q~)
    Delay(input~, max_delay~, delay_time~, feedback~) =>
      Delay(input=f(input), max_delay~, delay_time~, feedback~)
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
    Clip(input~, threshold~) => Clip(input=f(input), threshold~)
    Output(input~) => Output(input=f(input))
    Pan(input~, position~) => Pan(input=f(input), position~)
    StereoMixDown(input~) => StereoMixDown(input=f(input))
  }
}

///|
/// Create a constant-value node.
pub fn DspNode::constant(value : Double) -> DspNode {
  Constant(value~)
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn DspNode::oscillator(waveform : Waveform, freq : Double) -> DspNode {
  Oscillator(waveform~, frequency=freq)
}

///|
/// Create an oscillator node that reads frequency from another node (FM mode).
pub fn DspNode::oscillator_from(input : Int32, waveform : Waveform) -> DspNode {
  OscillatorFrom(input~, waveform~)
}

///|
/// Create a white-noise source node.
pub fn DspNode::noise(seed : UInt32) -> DspNode {
  Noise(seed~)
}

///|
/// Create a node that plays a recorded waveform from the compile context's
/// sample store (ADR-0026): sample `number` at MIDI `pitch`, times `speed`,
/// from `begin` to `end` as fractions of the waveform. At the waveform's root
/// pitch and speed 1 it plays the waveform as recorded; a number with no
/// waveform plays silence.
pub fn DspNode::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
) -> DspNode {
  SamplePlayer(number~, pitch~, speed~, begin~, end~)
}

///|
/// Create an ADSR envelope source node; times are in seconds.
pub fn DspNode::adsr(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> DspNode {
  Adsr(attack~, decay~, sustain~, release~)
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn DspNode::biquad(
  input~ : Int32,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  Biquad(input~, mode~, cutoff=cutoff_hz, q~)
}

///|
/// Create a fixed-delay node from one upstream node; times are in seconds.
pub fn DspNode::delay(
  input~ : Int32,
  max_delay~ : Double,
  delay~ : Double = max_delay,
  feedback~ : Double = 0.0,
) -> DspNode {
  Delay(input~, max_delay~, delay_time=delay, feedback~)
}

///|
/// Create an in-place gain node from one upstream node.
pub fn DspNode::gain(input : Int32, amount : Double) -> DspNode {
  Gain(input~, envelope=None, amount~)
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
/// The output is: input_signal * envelope_buffer * amount.
pub fn DspNode::envelope_gain(
  input~ : Int32,
  envelope~ : Int32,
  amount~ : Double,
) -> DspNode {
  Gain(input~, envelope=Some(envelope), amount~)
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn DspNode::mul(left : Int32, right : Int32) -> DspNode {
  Mul(left~, right~)
}

///|
/// Create a mix node from two upstream nodes.
pub fn DspNode::mix(left : Int32, right : Int32) -> DspNode {
  Mix(left~, right~)
}

///|
/// Create a clip node from one upstream node.
pub fn DspNode::clip(input : Int32, threshold : Double) -> DspNode {
  Clip(input~, threshold~)
}

///|
/// Mark the final output node.
pub fn DspNode::output(input : Int32) -> DspNode {
  Output(input~)
}

///|
/// Create a pan node: one mono upstream node, panned to stereo.
pub fn DspNode::pan(input : Int32, position : Double) -> DspNode {
  Pan(input~, position~)
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node from one stereo
/// upstream node.
pub fn DspNode::stereo_mixdown(input : Int32) -> DspNode {
  StereoMixDown(input~)
}

///|
/// What a settable parameter accepts: the one statement of parameter
/// domains, in the parse rules of the `@dsp` types the graph compiles to. A
/// document admits a value in its domain at some sample rate
/// (`contains_at_some_rate`); a host's raw value is checked at the graph's
/// rate (`contains`); a bound score value is projected into it (`project`).
#derive(Eq, Debug)
pub(all) enum ParamDomain {
  Finite
  /// Envelope stage times in seconds.
  NonNegative
  /// Envelope sustain.
  UnitInterval
  /// Clip threshold, filter Q.
  Positive
  Cutoff
  Feedback
  /// Delay time in seconds, up to the node's maximum delay.
  DelayTime(Double)
}

///|
pub extend ParamDomain with Eq::{not_equal, equal}

///|
pub extend ParamDomain with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The value of `node`'s `param`, or `None` when the node has no such
/// parameter.
pub fn param_value(node : DspNode, param : GraphParam) -> Double? {
  match (node, param) {
    (Constant(value~), Value) => Some(value)
    (Oscillator(frequency~, ..), Frequency) => Some(frequency)
    (Adsr(attack~, ..), Attack) => Some(attack)
    (Adsr(decay~, ..), Decay) => Some(decay)
    (Adsr(sustain~, ..), Sustain) => Some(sustain)
    (Adsr(release~, ..), Release) => Some(release)
    (Biquad(cutoff~, ..), Cutoff) => Some(cutoff)
    (Biquad(q~, ..), Q) => Some(q)
    (Delay(delay_time~, ..), DelayTime) => Some(delay_time)
    (Delay(feedback~, ..), Feedback) => Some(feedback)
    (Gain(amount~, ..), Amount) => Some(amount)
    (Clip(threshold~, ..), Threshold) => Some(threshold)
    (Pan(position~, ..), Position) => Some(position)
    (SamplePlayer(number~, ..), Number) => Some(number)
    (SamplePlayer(pitch~, ..), Pitch) => Some(pitch)
    (SamplePlayer(speed~, ..), Speed) => Some(speed)
    (SamplePlayer(begin~, ..), Begin) => Some(begin)
    (SamplePlayer(end~, ..), End) => Some(end)
    _ => None
  }
}

///|
/// `node` with `param` set to `value`, or `node` when it has no such
/// parameter.
pub fn with_param(
  node : DspNode,
  param : GraphParam,
  value : Double,
) -> DspNode {
  match (node, param) {
    (Constant(_), Value) => Constant(value~)
    (Oscillator(waveform~, ..), Frequency) =>
      Oscillator(waveform~, frequency=value)
    (Adsr(decay~, sustain~, release~, ..), Attack) =>
      Adsr(attack=value, decay~, sustain~, release~)
    (Adsr(attack~, sustain~, release~, ..), Decay) =>
      Adsr(attack~, decay=value, sustain~, release~)
    (Adsr(attack~, decay~, release~, ..), Sustain) =>
      Adsr(attack~, decay~, sustain=value, release~)
    (Adsr(attack~, decay~, sustain~, ..), Release) =>
      Adsr(attack~, decay~, sustain~, release=value)
    (Biquad(input~, mode~, q~, ..), Cutoff) =>
      Biquad(input~, mode~, cutoff=value, q~)
    (Biquad(input~, mode~, cutoff~, ..), Q) =>
      Biquad(input~, mode~, cutoff~, q=value)
    (Delay(input~, max_delay~, feedback~, ..), DelayTime) =>
      Delay(input~, max_delay~, delay_time=value, feedback~)
    (Delay(input~, max_delay~, delay_time~, ..), Feedback) =>
      Delay(input~, max_delay~, delay_time~, feedback=value)
    (Gain(input~, envelope~, ..), Amount) =>
      Gain(input~, envelope~, amount=value)
    (Clip(input~, ..), Threshold) => Clip(input~, threshold=value)
    (Pan(input~, ..), Position) => Pan(input~, position=value)
    (SamplePlayer(pitch~, speed~, begin~, end~, ..), Number) =>
      SamplePlayer(number=value, pitch~, speed~, begin~, end~)
    (SamplePlayer(number~, speed~, begin~, end~, ..), Pitch) =>
      SamplePlayer(number~, pitch=value, speed~, begin~, end~)
    (SamplePlayer(number~, pitch~, begin~, end~, ..), Speed) =>
      SamplePlayer(number~, pitch~, speed=value, begin~, end~)
    (SamplePlayer(number~, pitch~, speed~, end~, ..), Begin) =>
      SamplePlayer(number~, pitch~, speed~, begin=value, end~)
    (SamplePlayer(number~, pitch~, speed~, begin~, ..), End) =>
      SamplePlayer(number~, pitch~, speed~, begin~, end=value)
    _ => node
  }
}

///|
/// The domain of `node`'s `param`, or `None` when the param is not settable.
pub fn param_domain(node : DspNode, param : GraphParam) -> ParamDomain? {
  guard param_value(node, param) is Some(_) else { return None }
  Some(
    match param {
      Value
      | Frequency
      | Amount
      | Position
      | Number
      | Pitch
      | Speed
      | Begin
      | End => Finite
      Attack | Decay | Release => NonNegative
      Sustain => UnitInterval
      Threshold | Q => Positive
      Cutoff => ParamDomain::Cutoff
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
pub fn invalid_param(node : DspNode) -> (GraphParam, Double)? {
  for param in all_graph_params {
    guard param_domain(node, param) is Some(domain) &&
      param_value(node, param) is Some(value) else {
      continue
    }
    guard domain.contains_at_some_rate(value) else {
      return Some((param, value))
    }
  }
  None
}

///|
/// Does `node` accept SetParam on `param`?
pub fn node_accepts_param(node : DspNode, param : GraphParam) -> Bool {
  param_value(node, param) is Some(_)
}

///|
/// Whether `value` lies in the domain at some sample rate.
pub fn ParamDomain::contains_at_some_rate(
  self : ParamDomain,
  value : Double,
) -> Bool {
  match self {
    Finite => @dsp.is_finite(value)
    NonNegative => @dsp.is_stage_time(value)
    UnitInterval => @dsp.is_sustain_level(value)
    Positive | Cutoff => @dsp.is_finite_positive(value)
    Feedback => @dsp.is_feedback_amount(value)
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
    Cutoff => @dsp.is_cutoff_frequency(value, sample_rate)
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
/// template: its authoring position and name, param and domain. Every graph
/// compiled from that template has it, so writing to one cannot fail.
#derive(Debug, Eq)
pub(all) struct ParamTarget {
  node : Int32
  name : String
  param : GraphParam
  domain : ParamDomain
}

///|
pub extend ParamTarget with Eq::{not_equal, equal}

///|
pub extend ParamTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The position of `name` in `names`, or -1. Allocates nothing.
pub fn name_position(names : FixedArray[String], name : String) -> Int32 {
  for index in 0..<names.length() {
    if names[index] == name {
      return index
    }
  }
  -1
}
