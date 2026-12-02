///|
/// Typed rejection reason for graph compilation, naming the nodes involved.
#derive(Debug)
pub(all) enum GraphCompileError {
  MissingOutput(DspNodeKind)
  MultipleOutputs(DspNodeKind)
  WrongOutputKind(String, DspNodeKind, DspNodeKind)
  InvalidParamValue(String, DspNodeKind, GraphParamSlot, Double)
  InvalidDelaySamples(String, Int32, Int32)
  UnreachableNode(String)
  /// A feedback edge from the first node to input slot `Int32` of the second.
  InvalidFeedbackEdge(String, String, Int32)
  DuplicateFeedbackInput(String, GraphTopologyInputSlot)
  InvalidTerminalShape(DspNodeKind)
}

///|
pub extend GraphCompileError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphCompileError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphCompileError with Show::{to_string, output}

///|
fn graph_input_slot_from_runtime(
  slot : @runtime.GraphInputSlot,
) -> GraphTopologyInputSlot {
  match slot {
    @runtime.GraphInputSlot::Input0 => GraphTopologyInputSlot::Input0
    @runtime.GraphInputSlot::Input1 => GraphTopologyInputSlot::Input1
  }
}

///|
/// `error`, whose positions are authoring positions of `template`.
fn graph_compile_error_from_runtime(
  error : @runtime.GraphCompileError,
  template : AnalyzedGraph,
) -> GraphCompileError {
  let name = position => template.name_at(position)
  match error {
    MissingOutput(kind) => MissingOutput(dsp_node_kind_from_model(kind))
    MultipleOutputs(kind) => MultipleOutputs(dsp_node_kind_from_model(kind))
    WrongOutputKind(index, actual, expected) =>
      WrongOutputKind(
        name(index),
        dsp_node_kind_from_model(actual),
        dsp_node_kind_from_model(expected),
      )
    InvalidParamValue(index, kind, slot, value) =>
      InvalidParamValue(
        name(index),
        dsp_node_kind_from_model(kind),
        graph_param_slot_from_model(slot),
        value,
      )
    InvalidDelaySamples(index, delay_samples, delay_max_samples) =>
      InvalidDelaySamples(name(index), delay_samples, delay_max_samples)
    UnreachableNode(index) => UnreachableNode(name(index))
    InvalidFeedbackEdge(source, target, slot) =>
      InvalidFeedbackEdge(name(source), name(target), slot)
    DuplicateFeedbackInput(target, slot) =>
      DuplicateFeedbackInput(name(target), graph_input_slot_from_runtime(slot))
    InvalidTerminalShape(kind) =>
      InvalidTerminalShape(dsp_node_kind_from_model(kind))
  }
}

///|
/// Compile a declarative mono graph and return a typed rejection reason when
/// compilation fails.
pub fn Dsp::compile_result(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[Dsp, GraphCompileError] {
  match @runtime.Dsp::compile_result(compiled_template.raw(), context) {
    Ok(compiled) => Ok(Dsp::from_internal(compiled))
    Err(error) =>
      Err(graph_compile_error_from_runtime(error, compiled_template))
  }
}

///|
/// Compile a declarative terminal-stereo graph and return a typed rejection
/// reason when compilation fails.
pub fn StereoDsp::compile_result(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[StereoDsp, GraphCompileError] {
  match @runtime.StereoDsp::compile_result(compiled_template.raw(), context) {
    Ok(compiled) => Ok(StereoDsp::from_internal(compiled))
    Err(error) =>
      Err(graph_compile_error_from_runtime(error, compiled_template))
  }
}
