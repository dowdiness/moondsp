///|
/// Typed rejection reason for graph compilation, identifying nodes by index.
#derive(Eq, Debug)
pub(all) suberror PatchCompileError {
  MissingOutput
  MultipleOutputs
  InvalidParamValue(
    node~ : Int32,
    kind~ : NodeKind,
    param~ : NodeParam,
    value~ : Double,
  )
  UnreachableNode(node~ : Int32)
  /// A feedback edge from `from` into input slot `slot` of `to`.
  InvalidFeedbackEdge(from~ : Int32, to~ : Int32, slot~ : InputSlot)
  WrongChannels(node~ : Int32, expected~ : Channels, actual~ : Channels)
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
