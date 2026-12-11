///|
/// Typed rejection reason for graph compilation, identifying nodes by index.
#derive(Eq, Debug)
pub(all) suberror PatchCompileError {
  MissingOutput
  MultipleOutputs
  InvalidParamValue(Int32, NodeKind, NodeParam, Double)
  UnreachableNode(Int32)
  /// A feedback edge from the first node into input slot
  /// `InputSlot` of the second.
  InvalidFeedbackEdge(Int32, Int32, InputSlot)
  WrongChannels(Int32, Channels, Channels)
}

///|
pub extend PatchCompileError with Eq::{not_equal, equal}

///|
pub extend PatchCompileError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for PatchCompileError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchCompileError with Show::{to_string, output}
