///|
/// Typed rejection reason for graph compilation, naming the nodes involved.
#derive(Debug)
pub enum GraphCompileError {
  MissingOutput
  MultipleOutputs
  InvalidParamValue(String, DspNodeKind, GraphParam, Double)
  InvalidDelayTime(String, Double, Double)
  UnreachableNode(String)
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
/// Compile a declarative mono graph and return a typed rejection reason when
/// compilation fails.
pub fn Dsp::compile_result(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Result[Dsp, GraphCompileError] {
  match build_template_program(compiled_template, context, Mono) {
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
  match build_template_program(compiled_template, context, Stereo) {
    Ok(program) => Ok(StereoDspProgram(program).instantiate())
    Err(error) => Err(error)
  }
}

///|
fn build_template_program(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  output : Channels,
) -> Result[GraphProgram, GraphCompileError] {
  let sample_rate = context.sample_rate().hz()
  let names = compiled_template.names()
  match
    authoring_graph_compile_error(
      compiled_template.authoring_nodes(),
      names,
      sample_rate,
    ) {
    Some(error) => return Err(error)
    None => ()
  }
  let index_map = compiled_template.index_map()
  match
    build_graph_program(
      compiled_template.optimized_nodes(),
      names,
      context,
      output,
      node_name=index => optimized_node_name(index_map, names, index),
    ) {
    Err(error) => Err(error)
    Ok(program) =>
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

///|
/// The name of the first authoring node `index_map` maps to optimized
/// position `index`.
fn optimized_node_name(
  index_map : FixedArray[Int32],
  names : FixedArray[String],
  index : Int32,
) -> String {
  for authoring in 0..<index_map.length() {
    if index_map[authoring] == index {
      return names[authoring]
    }
  }
  abort("every optimized node has an authoring origin")
}

///|
/// `node_name(i)` names `nodes[i]` in rejections.
fn build_graph_program(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
  output : Channels,
  node_name~ : (Int32) -> String = index => names[index],
) -> Result[GraphProgram, GraphCompileError] {
  let sample_rate = context.sample_rate().hz()
  let output_count = count_outputs(nodes)
  if output_count == 0 {
    return Err(GraphCompileError::MissingOutput)
  }
  if output_count > 1 {
    return Err(GraphCompileError::MultipleOutputs)
  }
  for index in 0..<nodes.length() {
    match invalid_params(index, nodes[index], sample_rate, node_name) {
      Some(error) => return Err(error)
      None => ()
    }
  }
  let output_index = match find_single_output_index(nodes) {
    Some(index) => index
    None => return Err(GraphCompileError::MissingOutput)
  }
  let marks = FixedArray::make(nodes.length(), 0)
  let order : Array[Int32] = []
  let raw_feedback_edges : Array[(Int32, Int32, Int32)] = []
  visit_graph_node_with_feedback(
    output_index, nodes, marks, order, raw_feedback_edges,
  )
  for index in 0..<nodes.length() {
    if marks[index] == 0 {
      return Err(GraphCompileError::UnreachableNode(node_name(index)))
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
    build_feedback_inputs(feedback_edges, order, node_name) {
    Err(error) => return Err(error)
    Ok(inputs) => inputs
  }
  match output_feedback_error(fixed_nodes, order, feedback_edges, node_name) {
    Some(error) => return Err(error)
    None => ()
  }
  let channels = match
    infer_channels(
      fixed_nodes, order, back_edge_input0_source, back_edge_input1_source, output,
      node_name,
    ) {
    Err(error) => return Err(error)
    Ok(channels) => channels
  }
  Ok({
    sample_rate,
    block_size: compiled_block_size(context),
    samples: context.samples(),
    nodes: fixed_nodes,
    channels,
    names,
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
  names : FixedArray[String],
  sample_rate : Double,
) -> GraphCompileError? {
  let output_index = match find_single_output_index(nodes) {
    Some(index) => index
    None => return None
  }
  let reachable = FixedArray::make(nodes.length(), false)
  mark_reachable(nodes, reachable, output_index)
  let node_name = index => names[index]
  for index in 0..<nodes.length() {
    if reachable[index] {
      match invalid_params(index, nodes[index], sample_rate, node_name) {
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
fn count_outputs(nodes : Array[DspNode]) -> Int32 {
  for node in nodes; count = 0 {
    if node.kind() is Output {
      continue count + 1
    }
    continue count
  } nobreak {
    count
  }
}

///|
/// The first of the node's settable parameters outside its domain;
/// `node_name(index)` names the node.
fn invalid_params(
  index : Int32,
  node : DspNode,
  sample_rate : Double,
  node_name : (Int32) -> String,
) -> GraphCompileError? {
  for param in @model.all_graph_params {
    guard @model.param_domain(node, param) is Some(domain) else { continue }
    let value = @model.node_param(node, param)
    guard !domain.contains(value, sample_rate) else { continue }
    return Some(
      match domain {
        DelayTime(max) =>
          GraphCompileError::InvalidDelayTime(
            node_name(index),
            node.delay_time(),
            max,
          )
        _ =>
          GraphCompileError::InvalidParamValue(
            node_name(index),
            node.kind(),
            param,
            value,
          )
      },
    )
  }
  None
}

///|
/// Feedback edges are between topological positions; `order[i]` is the
/// position `node_name` names for topological position `i`.
fn build_feedback_inputs(
  feedback_edges : FixedArray[(Int32, Int32, Int32)],
  order : Array[Int32],
  node_name : (Int32) -> String,
) -> Result[
  (FixedArray[Bool], FixedArray[Int32], FixedArray[Int32]),
  GraphCompileError,
] {
  let node_count = order.length()
  let self_enabled = FixedArray::make(node_count, false)
  let input0_sources = FixedArray::make(node_count, -1)
  let input1_sources = FixedArray::make(node_count, -1)
  for edge in feedback_edges {
    let source = edge.0
    let target = edge.1
    let slot = edge.2
    let sources = if slot == 0 {
      input0_sources
    } else if slot == 1 {
      input1_sources
    } else {
      return Err(
        GraphCompileError::InvalidFeedbackEdge(
          node_name(order[source]),
          node_name(order[target]),
          slot,
        ),
      )
    }
    if sources[target] >= 0 {
      return Err(
        GraphCompileError::DuplicateFeedbackInput(
          node_name(order[target]),
          if slot == 0 {
            Input0
          } else {
            Input1
          },
        ),
      )
    }
    sources[target] = source
    self_enabled[source] = true
  }
  Ok((self_enabled, input0_sources, input1_sources))
}
