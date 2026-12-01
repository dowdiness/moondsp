///|
/// Typed rejection reason for graph compilation.
///
/// Node indices reported by public `compile_result` entry points are original
/// authoring indices when they can be mapped from the analyzed template.
#derive(Debug, Eq)
pub enum GraphInputSlot {
  Input0
  Input1
}

///|
pub extend GraphInputSlot with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphInputSlot with Eq::{not_equal, equal}

///|
#derive(Debug)
pub enum GraphCompileError {
  MissingOutput(DspNodeKind)
  MultipleOutputs(DspNodeKind)
  WrongOutputKind(Int32, DspNodeKind, DspNodeKind)
  InvalidInput(Int32, DspNodeKind, GraphInputSlot, Int32)
  InvalidParamValue(Int32, DspNodeKind, GraphParamSlot, Double)
  InvalidDelaySamples(Int32, Int32, Int32)
  UnreachableNode(Int32)
  InvalidFeedbackEdge(Int32, Int32, Int32)
  DuplicateFeedbackInput(Int32, GraphInputSlot)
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
/// Compile a declarative mono graph and return a typed rejection reason when
/// compilation fails.
pub fn Dsp::compile_result(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[Dsp, GraphCompileError] {
  match
    build_template_program(compiled_template, context, DspNodeKind::Output) {
    Ok(program) => Ok(DspProgram(program).instantiate())
    Err(error) => Err(error)
  }
}

///|
/// Compile a declarative terminal-stereo graph and return a typed rejection
/// reason when compilation fails.
pub fn StereoDsp::compile_result(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[StereoDsp, GraphCompileError] {
  match
    build_template_program(
      compiled_template,
      context,
      DspNodeKind::StereoOutput,
    ) {
    Ok(program) => Ok(StereoDspProgram(program).instantiate())
    Err(error) => Err(error)
  }
}

///|
fn build_template_program(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  output_kind : DspNodeKind,
) -> Result[GraphProgram, GraphCompileError] {
  let sample_rate = context.sample_rate().hz()
  match
    authoring_graph_compile_error(
      compiled_template.authoring_nodes(),
      sample_rate,
      output_kind,
    ) {
    Some(error) => return Err(error)
    None => ()
  }
  let optimized = compiled_template.optimized_nodes()
  match build_graph_program(optimized, context, output_kind) {
    Err(error) =>
      Err(
        remap_graph_compile_error(
          error,
          compile_error_inverse_map(
            compiled_template.index_map(),
            optimized.length(),
          ),
        ),
      )
    Ok(program) => {
      let index_map = compiled_template.index_map()
      Ok({
        ..program,
        index_map: FixedArray::makei(compiled_template.length(), i => {
          let optimized_index = index_map[i]
          if optimized_index < 0 {
            -1
          } else {
            program.index_map[optimized_index]
          }
        }),
      })
    }
  }
}

///|
fn build_graph_program(
  nodes : Array[DspNode],
  context : DspContext,
  output_kind : DspNodeKind,
) -> Result[GraphProgram, GraphCompileError] {
  let sample_rate = context.sample_rate().hz()
  let output_count = count_output_kind(nodes, output_kind)
  if output_count == 0 {
    return Err(GraphCompileError::MissingOutput(output_kind))
  }
  if output_count > 1 {
    return Err(GraphCompileError::MultipleOutputs(output_kind))
  }
  for index in 0..<nodes.length() {
    match
      invalid_compile_node(
        index,
        nodes[index],
        nodes.length(),
        sample_rate,
        output_kind,
      ) {
      Some(error) => return Err(error)
      None => ()
    }
  }
  let output_index = match
    find_single_output_index_of_kind(nodes, output_kind) {
    Some(index) => index
    None => return Err(GraphCompileError::MissingOutput(output_kind))
  }
  let marks = FixedArray::make(nodes.length(), 0)
  let order : Array[Int32] = []
  let raw_feedback_edges : Array[(Int32, Int32, Int32)] = []
  visit_graph_node_with_feedback(
    output_index, nodes, marks, order, raw_feedback_edges,
  )
  for index in 0..<nodes.length() {
    if marks[index] == 0 {
      return Err(GraphCompileError::UnreachableNode(index))
    }
  }
  let topo_map = FixedArray::make(nodes.length(), -1)
  for new_index in 0..<order.length() {
    topo_map[order[new_index]] = new_index
  }
  let fixed_nodes = FixedArray::makei(nodes.length(), index => {
    @model.remap_node_inputs(nodes[order[index]], topo_map)
  })
  let feedback_edges = remapped_feedback_edges(raw_feedback_edges, topo_map)
  let (self_enabled, back_edge_input0_source, back_edge_input1_source) = match
    build_feedback_inputs(feedback_edges, fixed_nodes.length()) {
    Err(error) => return Err(error)
    Ok(inputs) => inputs
  }
  let valid_shape = if output_kind is DspNodeKind::Output {
    if feedback_edges.is_empty() {
      valid_terminal_mono_shapes(fixed_nodes)
    } else {
      valid_feedback_terminal_mono_graph(fixed_nodes, feedback_edges)
    }
  } else if feedback_edges.is_empty() {
    valid_terminal_stereo_shapes(fixed_nodes)
  } else {
    valid_feedback_terminal_stereo_graph(fixed_nodes, feedback_edges)
  }
  if !valid_shape {
    return Err(GraphCompileError::InvalidTerminalShape(output_kind))
  }
  Ok({
    sample_rate,
    block_size: compiled_block_size(context),
    samples: context.samples(),
    nodes: fixed_nodes,
    index_map: topo_map,
    feedback_edges,
    self_enabled,
    back_edge_input0_source,
    back_edge_input1_source,
  })
}

///|
/// Validate the reachable authoring graph before optimization can rewrite bad
/// references into sentinel `-1` inputs. Dead authoring nodes are ignored here
/// so diagnostics preserve compile compatibility with optimizer elimination.
fn authoring_graph_compile_error(
  nodes : Array[DspNode],
  sample_rate : Double,
  output_kind : DspNodeKind,
) -> GraphCompileError? {
  if count_output_kind(nodes, output_kind) != 1 {
    return None
  }
  let output_index = match
    find_single_output_index_of_kind(nodes, output_kind) {
    Some(index) => index
    None => return None
  }
  let reachable = FixedArray::make(nodes.length(), false)
  mark_reachable(nodes, reachable, output_index)
  for index in 0..<nodes.length() {
    if reachable[index] {
      match
        invalid_compile_node(
          index,
          nodes[index],
          nodes.length(),
          sample_rate,
          output_kind,
        ) {
        Some(error) => return Some(error)
        None => ()
      }
    }
  }
  None
}

///|
/// Iteratively mark an authoring node and its inputs as reachable using a
/// worklist. This is intentionally compile-diagnostic-local: the optimizer's
/// equivalent raw-model helper lives in `graph/internal/template`.
fn mark_reachable(
  nodes : Array[DspNode],
  reachable : FixedArray[Bool],
  start : Int32,
) -> Unit {
  let stack : Array[Int32] = [start]
  while !stack.is_empty() {
    let index = stack.pop().unwrap()
    if index < 0 || index >= nodes.length() || reachable[index] {
      continue
    }
    reachable[index] = true
    let node = nodes[index]
    if node.input0() >= 0 {
      stack.push(node.input0())
    }
    if node.input1() >= 0 {
      stack.push(node.input1())
    }
  }
}

///|
fn compile_error_inverse_map(
  index_map : FixedArray[Int32],
  optimized_count : Int32,
) -> FixedArray[Int32] {
  let inverse = FixedArray::make(optimized_count, -1)
  for authoring_index in 0..<index_map.length() {
    let optimized_index = index_map[authoring_index]
    if optimized_index >= 0 &&
      optimized_index < inverse.length() &&
      inverse[optimized_index] < 0 {
      inverse[optimized_index] = authoring_index
    }
  }
  inverse
}

///|
fn remap_compile_index(index : Int32, inverse : FixedArray[Int32]) -> Int32 {
  if index >= 0 && index < inverse.length() && inverse[index] >= 0 {
    inverse[index]
  } else {
    index
  }
}

///|
fn remap_graph_compile_error(
  error : GraphCompileError,
  inverse : FixedArray[Int32],
) -> GraphCompileError {
  match error {
    WrongOutputKind(index, actual, expected) =>
      GraphCompileError::WrongOutputKind(
        remap_compile_index(index, inverse),
        actual,
        expected,
      )
    InvalidInput(index, kind, slot, input) =>
      GraphCompileError::InvalidInput(
        remap_compile_index(index, inverse),
        kind,
        slot,
        input,
      )
    InvalidParamValue(index, kind, slot, value) =>
      GraphCompileError::InvalidParamValue(
        remap_compile_index(index, inverse),
        kind,
        slot,
        value,
      )
    InvalidDelaySamples(index, delay_samples, delay_max_samples) =>
      GraphCompileError::InvalidDelaySamples(
        remap_compile_index(index, inverse),
        delay_samples,
        delay_max_samples,
      )
    UnreachableNode(index) =>
      GraphCompileError::UnreachableNode(remap_compile_index(index, inverse))
    InvalidFeedbackEdge(source, target, slot) =>
      GraphCompileError::InvalidFeedbackEdge(
        remap_compile_index(source, inverse),
        remap_compile_index(target, inverse),
        slot,
      )
    DuplicateFeedbackInput(target, slot) =>
      GraphCompileError::DuplicateFeedbackInput(
        remap_compile_index(target, inverse),
        slot,
      )
    _ => error
  }
}

///|
fn count_output_kind(
  nodes : Array[DspNode],
  output_kind : DspNodeKind,
) -> Int32 {
  for node in nodes; count = 0 {
    if node.kind() == output_kind {
      continue count + 1
    }
    continue count
  } nobreak {
    count
  }
}

///|
/// The node's first invalid input, then its first settable parameter outside
/// its domain.
fn invalid_compile_node(
  index : Int32,
  node : DspNode,
  node_count : Int32,
  sample_rate : Double,
  output_kind : DspNodeKind,
) -> GraphCompileError? {
  let invalid_inputs : GraphCompileError? = match node.kind() {
    Constant | Noise | SamplePlayer | Adsr => None
    Oscillator if node.input0() < 0 => None
    Output | StereoOutput if node.kind() != output_kind =>
      Some(GraphCompileError::WrongOutputKind(index, node.kind(), output_kind))
    Gain if node.input1() < 0 =>
      invalid_unary_input_node(index, node, node_count)
    Gain | Mul | Mix =>
      match invalid_unary_input_node(index, node, node_count) {
        Some(error) => Some(error)
        None =>
          invalid_input(
            index,
            node.kind(),
            GraphInputSlot::Input1,
            node.input1(),
            node_count,
          )
      }
    _ => invalid_unary_input_node(index, node, node_count)
  }
  match invalid_inputs {
    Some(error) => Some(error)
    None => invalid_params(index, node, sample_rate)
  }
}

///|
/// The first of the node's settable parameters outside its domain.
fn invalid_params(
  index : Int32,
  node : DspNode,
  sample_rate : Double,
) -> GraphCompileError? {
  let slots : Array[GraphParamSlot] = [
    Value0,
    Value1,
    Value2,
    Value3,
    Value4,
    DelaySamples,
  ]
  for slot in slots {
    guard @model.param_domain(node, slot) is Some(domain) else { continue }
    let value = @model.node_param(node, slot)
    guard !domain.contains(value, sample_rate) else { continue }
    return Some(
      match domain {
        DelaySamples(max) =>
          GraphCompileError::InvalidDelaySamples(
            index,
            node.delay_samples(),
            max,
          )
        _ =>
          GraphCompileError::InvalidParamValue(index, node.kind(), slot, value)
      },
    )
  }
  None
}

///|
fn invalid_unary_input_node(
  index : Int32,
  node : DspNode,
  node_count : Int32,
) -> GraphCompileError? {
  invalid_input(
    index,
    node.kind(),
    GraphInputSlot::Input0,
    node.input0(),
    node_count,
  )
}

///|
fn invalid_input(
  index : Int32,
  kind : DspNodeKind,
  slot : GraphInputSlot,
  input : Int32,
  node_count : Int32,
) -> GraphCompileError? {
  if valid_reference(input, node_count) {
    None
  } else {
    Some(GraphCompileError::InvalidInput(index, kind, slot, input))
  }
}

///|
fn build_feedback_inputs(
  feedback_edges : FixedArray[(Int32, Int32, Int32)],
  node_count : Int32,
) -> Result[
  (FixedArray[Bool], FixedArray[Int32], FixedArray[Int32]),
  GraphCompileError,
] {
  let self_enabled = FixedArray::make(node_count, false)
  let input0_sources = FixedArray::make(node_count, -1)
  let input1_sources = FixedArray::make(node_count, -1)
  for edge in feedback_edges {
    let source = edge.0
    let target = edge.1
    let slot = edge.2
    if source < 0 || source >= node_count || target < 0 || target >= node_count {
      return Err(GraphCompileError::InvalidFeedbackEdge(source, target, slot))
    }
    if slot == 0 {
      if input0_sources[target] >= 0 {
        return Err(
          GraphCompileError::DuplicateFeedbackInput(
            target,
            GraphInputSlot::Input0,
          ),
        )
      }
      input0_sources[target] = source
    } else if slot == 1 {
      if input1_sources[target] >= 0 {
        return Err(
          GraphCompileError::DuplicateFeedbackInput(
            target,
            GraphInputSlot::Input1,
          ),
        )
      }
      input1_sources[target] = source
    } else {
      return Err(GraphCompileError::InvalidFeedbackEdge(source, target, slot))
    }
    self_enabled[source] = true
  }
  Ok((self_enabled, input0_sources, input1_sources))
}
