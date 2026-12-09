///|
#derive(Eq, Debug)
pub(all) enum NodeKind {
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
pub extend NodeKind with Eq::{not_equal, equal}

///|
pub extend NodeKind with @moonbitlang/core/debug.Debug::{to_repr}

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
pub(all) enum NodeParam {
  Value
  Frequency
  Gain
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
  Sample
  Pitch
  Speed
  Begin
  End
}

///|
pub extend NodeParam with Eq::{not_equal, equal}

///|
pub extend NodeParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for NodeParam with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend NodeParam with Show::{to_string, output}
