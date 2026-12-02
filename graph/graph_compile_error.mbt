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
fn graph_topology_input_slot_from_model(
  slot : @model.GraphTopologyInputSlot,
) -> GraphTopologyInputSlot {
  match slot {
    @model.GraphTopologyInputSlot::Input0 => GraphTopologyInputSlot::Input0
    @model.GraphTopologyInputSlot::Input1 => GraphTopologyInputSlot::Input1
  }
}

///|
/// Typed rejection reason for graph compilation, naming the nodes involved.
#derive(Debug)
pub(all) enum GraphCompileError {
  MissingOutput
  MultipleOutputs
  InvalidParamValue(String, DspNodeKind, GraphParam, Double)
  InvalidDelayTime(String, Double, Double)
  UnreachableNode(String)
  /// A feedback edge from the first node to input slot `Int32` of the second.
  InvalidFeedbackEdge(String, String, Int32)
  DuplicateFeedbackInput(String, GraphTopologyInputSlot)
  WrongChannels(String, Channels, Channels)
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
fn graph_compile_error_from_runtime(
  error : @runtime.GraphCompileError,
) -> GraphCompileError {
  match error {
    MissingOutput => MissingOutput
    MultipleOutputs => MultipleOutputs
    InvalidParamValue(name, kind, param, value) =>
      InvalidParamValue(
        name,
        dsp_node_kind_from_model(kind),
        graph_param_from_model(param),
        value,
      )
    InvalidDelayTime(name, delay, max_delay) =>
      InvalidDelayTime(name, delay, max_delay)
    UnreachableNode(name) => UnreachableNode(name)
    InvalidFeedbackEdge(source, target, slot) =>
      InvalidFeedbackEdge(source, target, slot)
    DuplicateFeedbackInput(target, slot) =>
      DuplicateFeedbackInput(target, graph_topology_input_slot_from_model(slot))
    WrongChannels(name, needed, got) =>
      WrongChannels(name, channels_from_model(needed), channels_from_model(got))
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
    Err(error) => Err(graph_compile_error_from_runtime(error))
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
    Err(error) => Err(graph_compile_error_from_runtime(error))
  }
}
