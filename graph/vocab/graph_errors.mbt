///|
/// Typed rejection reason for graph compilation, naming the nodes involved.
#derive(Eq, Debug)
pub(all) suberror GraphCompileError {
  MissingOutput
  MultipleOutputs
  InvalidParamValue(String, DspNodeKind, GraphParam, Double)
  UnreachableNode(String)
  /// A feedback edge from the first node to input slot `Int32` of the second.
  InvalidFeedbackEdge(String, String, Int32)
  DuplicateFeedbackInput(String, GraphTopologyInputSlot)
  WrongChannels(String, Channels, Channels)
}

///|
pub extend GraphCompileError with Eq::{not_equal, equal}

///|
pub extend GraphCompileError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphCompileError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphCompileError with Show::{to_string, output}

///|
/// Why a hot swap cannot queue a replacement graph.
#derive(Debug)
pub(all) suberror HotSwapQueueError {
  SampleRateMismatch(Double, Double)
  BlockCapacityMismatch(Int32, Int32)
  ChannelMismatch(Channels, Channels)
}

///|
pub extend HotSwapQueueError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for HotSwapQueueError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend HotSwapQueueError with Show::{to_string, output}

///|
/// Why a hot swap cannot be made.
#derive(Debug)
pub(all) suberror HotSwapError {
  /// A crossfade of a negative number of samples.
  NegativeCrossfade(Int32)
}

///|
pub extend HotSwapError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for HotSwapError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend HotSwapError with Show::{to_string, output}
