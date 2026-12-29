///|
fn build_template_program(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  is_set~ : (Int32) -> Bool,
  glides~ : Bool = false,
  channels? : Channels,
) -> GraphProgram raise PatchCompileError {
  let sample_rate = context.sample_rate
  if authoring_graph_compile_error(
      compiled_template.template_nodes(),
      index => compiled_template.authoring_index(index),
      sample_rate,
    )
    is Some(error) {
    raise error
  }
  build_graph_program(
    compiled_template.optimized_nodes(),
    context,
    is_set~,
    glides~,
    channels?,
    node_id=index => optimized_node_authoring_index(compiled_template, index),
  )
}

///|
/// The authoring node index of the node of `analyzed` at optimized position
/// `index`.
fn optimized_node_authoring_index(
  analyzed : AnalyzedGraph,
  index : Int32,
) -> Int32 {
  for authoring in 0..<analyzed.length() {
    if analyzed.live_position(authoring) == Some(index) {
      return analyzed.authoring_index(authoring)
    }
  }
  abort("every optimized node has an authoring origin")
}

///|
/// `node_id(i)` identifies `nodes[i]` in rejections, and `is_set(i)` says whether a host can
/// change a value of it. `glides` is that of `CompiledGraph::compile`.
fn build_graph_program(
  nodes : Array[DspNode[Int32]],
  context : DspContext,
  is_set~ : (Int32) -> Bool,
  glides~ : Bool = false,
  channels? : Channels,
  node_id~ : (Int32) -> Int32 = index => index,
) -> GraphProgram raise PatchCompileError {
  let sample_rate = context.sample_rate
  let output_count = count_outputs(nodes)
  if output_count == 0 {
    raise PatchCompileError::MissingOutput
  }
  if output_count > 1 {
    raise PatchCompileError::MultipleOutputs
  }
  for index in 0..<nodes.length() {
    if invalid_params(index, nodes[index], sample_rate, node_id) is Some(error) {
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
  let loops = AgoLoops(nodes)
  let visit = root => {
    visit_graph_node_with_feedback(
      root, nodes, loops, marks, order, raw_feedback_edges,
    )
  }
  let reachable = FixedArray::make(nodes.length(), false)
  @model.mark_reachable(nodes, reachable, output_index)
  let closing = loops.closing.filter(index => reachable[index])
  // The times come first, so that they are known when a loop begins.
  for index in closing {
    if nodes[index] is Ago(time~, ..) {
      visit(time)
    }
  }
  for index in closing {
    if nodes[index] is Ago(input~, ..) {
      visit(input)
    }
  }
  visit(output_index)
  for index in 0..<nodes.length() {
    if marks[index] == 0 {
      raise PatchCompileError::UnreachableNode(node=node_id(index))
    }
  }
  let growth = LoopGrowth(loops, nodes, order, raw_feedback_edges, is_set)
  let growing = growth.growing()
  let longest_glides = nodes.mapi((index, node) => {
    if loops.sets_time[index] {
      Some(growth.longest_glide(index, context))
    } else if glides && node is Param(_) {
      Some(@double.infinity)
    } else {
      None
    }
  })
  let topo_map = FixedArray::make(nodes.length(), 0)
  for new_index in 0..<order.length() {
    topo_map[order[new_index]] = new_index
  }
  let fixed_nodes = FixedArray::makei(nodes.length(), index => {
    @model.map_node_inputs(nodes[order[index]], input => topo_map[input])
  })
  let feedback_edges = remapped_feedback_edges(raw_feedback_edges, topo_map)
  let taps = feedback_taps(feedback_edges, nodes.length())
  if output_feedback_error(fixed_nodes, order, feedback_edges, node_id)
    is Some(error) {
    raise error
  }
  let channels = infer_channels(fixed_nodes, order, channels, node_id)
  let rates = @model.classify_rates(fixed_nodes)
  {
    sample_rate,
    block_size: context.block_size,
    samples: context.samples,
    nodes: fixed_nodes,
    channels,
    rates,
    compiled_of: topo_map,
    feedback_edges,
    taps,
    closes: FixedArray::makei(nodes.length(), index => {
      loops.closes[order[index]]
    }),
    glides: FixedArray::makei(nodes.length(), index => {
      longest_glides[order[index]]
    }),
    times_are_known: loops.times_are_known,
    can_grow: FixedArray::makei(nodes.length(), index => growing[order[index]]),
    lane_of: lane_offsets(channels, taps),
  }
}

///|
/// The first parameter of the reachable authoring graph outside its domain
/// at `sample_rate`, identifying nodes by authoring index. Dead authoring
/// nodes are ignored here so diagnostics preserve compile compatibility with
/// optimizer elimination.
fn authoring_graph_compile_error(
  nodes : Array[DspNode[Int32]],
  node_id : (Int32) -> Int32,
  sample_rate : @dsp.SampleRate,
) -> PatchCompileError? {
  let output_index = match find_single_output_index(nodes) {
    Some(index) => index
    None => return None
  }
  let reachable = FixedArray::make(nodes.length(), false)
  @model.mark_reachable(nodes, reachable, output_index)
  for index in 0..<nodes.length() {
    if reachable[index] {
      match invalid_params(index, nodes[index], sample_rate, node_id) {
        Some(error) => return Some(error)
        None => ()
      }
    }
  }
  None
}

///|
fn count_outputs(nodes : Array[DspNode[Int32]]) -> Int32 {
  let mut count = 0
  for node in nodes {
    if node.kind() is Output {
      count += 1
    }
  }
  count
}

///|
/// The first of the node's settable parameters outside its domain at
/// `sample_rate`; `node_id(index)` identifies the node.
fn invalid_params(
  index : Int32,
  node : DspNode[Int32],
  sample_rate : @dsp.SampleRate,
  node_id : (Int32) -> Int32,
) -> PatchCompileError? {
  @model.invalid_param_at(node, sample_rate).map(invalid => {
    let (param, value) = invalid
    PatchCompileError::InvalidParamValue(
      node=node_id(index),
      kind=node.kind(),
      param~,
      value~,
    )
  })
}

///|
/// The source of each feedback edge, ascending, once each, among
/// `node_count` topological positions.
fn feedback_taps(
  feedback_edges : FixedArray[(Int32, Int32, InputSlot)],
  node_count : Int32,
) -> FixedArray[Int32] {
  let tapped = FixedArray::make(node_count, false)
  for (from, _, _) in feedback_edges {
    tapped[from] = true
  }
  let taps = []
  for index in 0..<node_count {
    if tapped[index] {
      taps.push(index)
    }
  }
  FixedArray::from_array(taps)
}
