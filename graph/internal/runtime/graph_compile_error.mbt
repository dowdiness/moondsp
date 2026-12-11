///|
fn build_template_program(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  channels? : Channels,
) -> GraphProgram raise PatchCompileError {
  let sample_rate = context.sample_rate()
  let names = compiled_template.names()
  if authoring_graph_compile_error(
      compiled_template.template_nodes(),
      names,
      sample_rate,
    )
    is Some(error) {
    raise error
  }
  let program = build_graph_program(
    compiled_template.optimized_nodes(),
    names,
    context,
    channels?,
    node_name=index => optimized_node_name(compiled_template, index),
  )
  {
    ..program,
    index_map: FixedArray::makei(compiled_template.length(), i => {
      compiled_template.live_position(i).map(live => program.compiled_of[live])
    }),
  }
}

///|
/// The name of the authoring node of `analyzed` at optimized position
/// `index`.
fn optimized_node_name(analyzed : AnalyzedGraph, index : Int32) -> String {
  for authoring in 0..<analyzed.length() {
    if analyzed.live_position(authoring) == Some(index) {
      return analyzed.names()[authoring]
    }
  }
  abort("every optimized node has an authoring origin")
}

///|
/// `node_name(i)` names `nodes[i]` in rejections.
fn build_graph_program(
  nodes : Array[DspNode[Int32]],
  names : FixedArray[String],
  context : DspContext,
  channels? : Channels,
  node_name~ : (Int32) -> String = index => names[index],
) -> GraphProgram raise PatchCompileError {
  let sample_rate = context.sample_rate()
  let output_count = count_outputs(nodes)
  if output_count == 0 {
    raise PatchCompileError::MissingOutput
  }
  if output_count > 1 {
    raise PatchCompileError::MultipleOutputs
  }
  for index in 0..<nodes.length() {
    if invalid_params(index, nodes[index], sample_rate, node_name)
      is Some(error) {
      raise error
    }
  }
  let output_index = match find_single_output_index(nodes) {
    Some(index) => index
    None => raise PatchCompileError::MissingOutput
  }
  let marks = FixedArray::make(nodes.length(), 0)
  let order : Array[Int32] = []
  let raw_feedback_edges : Array[(Int32, Int32, InputSlot)] = []
  visit_graph_node_with_feedback(
    output_index, nodes, marks, order, raw_feedback_edges,
  )
  for index in 0..<nodes.length() {
    if marks[index] == 0 {
      raise PatchCompileError::UnreachableNode(node_name(index))
    }
  }
  let topo_map = FixedArray::make(nodes.length(), 0)
  for new_index in 0..<order.length() {
    topo_map[order[new_index]] = new_index
  }
  let fixed_nodes = FixedArray::makei(nodes.length(), index => {
    @model.map_node_inputs(nodes[order[index]], input => topo_map[input])
  })
  let feedback_edges = remapped_feedback_edges(raw_feedback_edges, topo_map)
  let taps = feedback_taps(feedback_edges, nodes.length())
  if output_feedback_error(fixed_nodes, order, feedback_edges, node_name)
    is Some(error) {
    raise error
  }
  let channels = infer_channels(fixed_nodes, order, channels, node_name)
  let rates = @model.classify_rates(fixed_nodes)
  {
    sample_rate,
    block_size: context.block_size(),
    samples: context.samples(),
    nodes: fixed_nodes,
    channels,
    rates,
    names,
    index_map: FixedArray::makei(nodes.length(), i => Some(topo_map[i])),
    compiled_of: topo_map,
    feedback_edges,
    taps,
    lane_of: lane_offsets(channels, taps),
  }
}

///|
/// The first parameter of the reachable authoring graph outside its domain
/// at `sample_rate`, naming nodes by authoring name. Dead authoring nodes are
/// ignored here so diagnostics preserve compile compatibility with optimizer
/// elimination.
fn authoring_graph_compile_error(
  nodes : Array[DspNode[Int32]],
  names : FixedArray[String],
  sample_rate : @dsp.SampleRate,
) -> PatchCompileError? {
  let output_index = match find_single_output_index(nodes) {
    Some(index) => index
    None => return None
  }
  let reachable = FixedArray::make(nodes.length(), false)
  @model.mark_reachable(nodes, reachable, output_index)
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
fn count_outputs(nodes : Array[DspNode[Int32]]) -> Int32 {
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
/// The first of the node's settable parameters outside its domain at
/// `sample_rate`; `node_name(index)` names the node.
fn invalid_params(
  index : Int32,
  node : DspNode[Int32],
  sample_rate : @dsp.SampleRate,
  node_name : (Int32) -> String,
) -> PatchCompileError? {
  for param in @model.all_graph_params {
    guard @model.param_domain(node, param) is Some(domain) &&
      @model.param_value(node, param) is Some(value) else {
      continue
    }
    guard !domain.admits_at(value, sample_rate) else { continue }
    return Some(
      PatchCompileError::InvalidParamValue(
        node_name(index),
        node.kind(),
        param,
        value,
      ),
    )
  }
  None
}

///|
/// The source of each feedback edge, ascending, once each, among
/// `node_count` topological positions.
fn feedback_taps(
  feedback_edges : FixedArray[(Int32, Int32, InputSlot)],
  node_count : Int32,
) -> FixedArray[Int32] {
  let tapped = FixedArray::make(node_count, false)
  for edge in feedback_edges {
    tapped[edge.0] = true
  }
  let taps = []
  for index in 0..<node_count {
    if tapped[index] {
      taps.push(index)
    }
  }
  FixedArray::from_array(taps)
}
