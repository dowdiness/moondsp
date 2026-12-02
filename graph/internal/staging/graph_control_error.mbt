///|
/// Failure reason for staging-layer runtime control APIs.
#derive(Debug)
pub enum GraphControlError {
  UnknownNode(String)
  /// The authoring node existed but was eliminated by graph optimization.
  OrphanNode(String)
  InvalidGateNode(String, DspNodeKind)
  InvalidSlotForNode(String, DspNodeKind, GraphParamSlot)
  InvalidParamValue(String, DspNodeKind, GraphParamSlot, Double)
}

///|
pub extend GraphControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphControlError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphControlError with Show::{to_string, output}

///|
fn graph_control_error_from_runtime(
  error : @runtime.GraphControlError,
) -> GraphControlError {
  match error {
    @runtime.GraphControlError::UnknownNode(name) =>
      GraphControlError::UnknownNode(name)
    @runtime.GraphControlError::OrphanNode(name) =>
      GraphControlError::OrphanNode(name)
    @runtime.GraphControlError::InvalidGateNode(name, kind) =>
      GraphControlError::InvalidGateNode(name, kind)
    @runtime.GraphControlError::InvalidSlotForNode(name, kind, slot) =>
      GraphControlError::InvalidSlotForNode(name, kind, slot)
    @runtime.GraphControlError::InvalidParamValue(name, kind, slot, value) =>
      GraphControlError::InvalidParamValue(name, kind, slot, value)
  }
}

///|
fn graph_control_result_from_runtime(
  result : Result[Unit, @runtime.GraphControlError],
) -> Result[Unit, GraphControlError] {
  match result {
    Ok(_) => Ok(())
    Err(error) => Err(graph_control_error_from_runtime(error))
  }
}

///|
fn[T] graph_control_value_result_from_runtime(
  result : Result[T, @runtime.GraphControlError],
) -> Result[T, GraphControlError] {
  match result {
    Ok(value) => Ok(value)
    Err(error) => Err(graph_control_error_from_runtime(error))
  }
}
