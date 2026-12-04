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
/// An input slot of a node.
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
