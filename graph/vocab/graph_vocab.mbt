///|
#derive(Eq, Debug)
pub(all) enum NodeKind {
  Constant
  Param
  Oscillator
  Noise
  Adsr
  Shape
  Filter
  Delay
  Ago
  Comb
  Gain
  Mix
  Calculate
  Clip
  Waveshape
  SampleHold
  Output
  Pan
  StereoMixDown
  SamplePlayer
  ExternalInput
  Vibrato
}

///|
#derive(Eq, Debug)
pub(all) enum Channels {
  Mono
  Stereo
}

///|
/// The number of lanes a signal of this channel count fills.
pub fn Channels::width(self : Channels) -> Int32 {
  match self {
    Mono => 1
    Stereo => 2
  }
}

///|
/// An input slot of a node.
#derive(Eq, Debug)
pub(all) enum InputSlot {
  Input0
  Input1
  Input2
  Input3
}

///|
/// Runtime-updatable numeric graph parameters, named by what they set.
#derive(Eq, Debug)
pub(all) enum NodeParam {
  Value
  Gain
  Position
  Threshold
  Q
  Feedback
  DelayTime
  Attack
  Hold
  Decay
  Sustain
  Release
  Sample
  Pitch
  Speed
  Begin
  End
  LoopSamples
  VibratoDepth
  VibratoRate
}

///|
pub impl Show for NodeParam with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend NodeParam with Show::{to_string, output}

///|
/// Static evaluation rate of a graph signal, inferred once at analysis time.
#derive(Eq, Debug)
pub(all) enum SignalRate {
  Constant
  ControlRate
  AudioRate
}

///|
/// The higher (faster) rate of `self` and `other`.
pub fn SignalRate::join(self : SignalRate, other : SignalRate) -> SignalRate {
  match (self, other) {
    (AudioRate, _) | (_, AudioRate) => AudioRate
    (ControlRate, _) | (_, ControlRate) => ControlRate
    (Constant, Constant) => Constant
  }
}
