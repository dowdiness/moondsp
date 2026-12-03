///|
/// Shared internal graph state for both mono and stereo compiled DSP graphs.
/// Both Dsp and StereoDsp wrap this struct as newtypes.
///
/// All three buffer families (buffers, left_buffers, right_buffers) are allocated
/// for every node regardless of mono/stereo variant. Mono nodes write only to
/// `buffers`; stereo nodes write only to `left_buffers`/`right_buffers`. This
/// uniform layout enables hot-swap state copy without knowing the variant.
/// After the node lanes come the tap lanes, one sample longer: tap `t` holds
/// `taps[t]` one sample late, and an input closing a cycle reads it.
pub struct CompiledGraph {
  priv compile_sample_rate : @dsp.SampleRate
  priv template : FixedArray[@model.DspNode]
  /// Each compiled node's model node, a copy of its template node: the
  /// parameter cells the compiled node reads and `set` writes.
  priv sources : FixedArray[@model.DspNode]
  /// Each compiled node's channel count.
  priv channels : FixedArray[Channels]
  /// Each authoring node's name, in authoring order.
  priv names : FixedArray[String]
  priv index_map : FixedArray[Int32]
  // Mono signal path buffers — one per node, then one per tap
  priv buffers : FixedArray[AudioBuffer]
  // Stereo signal path buffers — one pair per node, then one per tap
  priv left_buffers : FixedArray[AudioBuffer]
  priv right_buffers : FixedArray[AudioBuffer]
  priv nodes : FixedArray[CompiledNode]
  /// The source of each cycle-closing input, ascending, once each.
  priv taps : FixedArray[Int32]
  /// The nodes from the first that reads a tap lane up to the last tap
  /// source, which run sample by sample; empty without cycles.
  priv cycle_from : Int32
  priv cycle_until : Int32
  // Each tap source's last sample of the previous block
  priv self_values : FixedArray[Double]
  priv self_left_values : FixedArray[Double]
  priv self_right_values : FixedArray[Double]
  // Pre-computed pan gains — trig is done once per block, not per sample
  priv pan_left_gains : FixedArray[Double]
  priv pan_right_gains : FixedArray[Double]
  priv mut last_sanitized_count : Int32
}

///|
pub fn CompiledGraph::compile_sample_rate(self : CompiledGraph) -> Double {
  self.compile_sample_rate.hz()
}

///|
/// Executable buffer-based DSP graph compiled from `DspNode`s.
struct Dsp(CompiledGraph)

///|
/// Executable terminal-stereo graph compiled from `DspNode`s.
struct StereoDsp(CompiledGraph)

///|
pub fn Dsp::from_graph(graph : CompiledGraph) -> Dsp {
  Dsp(graph)
}

///|
pub fn Dsp::raw_graph(self : Dsp) -> CompiledGraph {
  self.0
}

///|
pub fn StereoDsp::from_graph(graph : CompiledGraph) -> StereoDsp {
  StereoDsp(graph)
}

///|
pub fn StereoDsp::raw_graph(self : StereoDsp) -> CompiledGraph {
  self.0
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call. Returns 0 if output was clean.
pub fn Dsp::last_sanitized_count(self : Dsp) -> Int32 {
  self.0.last_sanitized_count
}

///|
pub fn StereoDsp::last_sanitized_count(self : StereoDsp) -> Int32 {
  self.0.last_sanitized_count
}

///|
/// True when the compiled graph has a cycle, whose nodes render sample by
/// sample.
pub fn Dsp::has_feedback_edges(self : Dsp) -> Bool {
  !self.0.taps.is_empty()
}

///|
pub fn StereoDsp::has_feedback_edges(self : StereoDsp) -> Bool {
  !self.0.taps.is_empty()
}

///|
/// Compile a declarative mono graph into an executable buffer graph, or
/// raise why its topology is rejected (no reachable `Output`, an invalid
/// feedback cycle, a stereo signal at the output).
///
/// Accepts a `AnalyzedGraph` (the runtime exchange boundary per
/// ADR-0010). Produce the input via `AnalyzedGraph::analyze(nodes)` or
/// `GraphBuilder::analyze`.
pub fn Dsp::compile(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> Dsp raise GraphCompileError {
  let program = build_template_program(compiled_template, context, Mono)
  DspProgram(program).instantiate()
}

///|
/// Compile without optimization, keeping every authoring position. `names[i]`
/// names `nodes[i]`.
pub fn Dsp::compile_raw(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
) -> Dsp raise GraphCompileError {
  let program = build_graph_program(nodes, names, context, Mono)
  DspProgram(program).instantiate()
}

///|
/// Allocate independent execution state from an already checked graph program.
fn GraphProgram::instantiate(self : GraphProgram) -> CompiledGraph {
  let node_count = self.nodes.length()
  let block_size = self.block_size
  let compile_sample_rate = self.sample_rate
  let lane = index => {
    AudioBuffer::filled(
      if index < node_count {
        block_size
      } else {
        block_size + 1
      },
    )
  }
  let lane_count = node_count + self.taps.length()
  let buffers = FixedArray::makei(lane_count, lane)
  let left_buffers = FixedArray::makei(lane_count, lane)
  let right_buffers = FixedArray::makei(lane_count, lane)
  let sources = FixedArray::makei(node_count, index => {
    @model.clone_node(self.nodes[index])
  })
  let nodes = FixedArray::makei(node_count, index => {
    compile_node(
      sources[index],
      self.channels[index],
      self.input_lanes(index),
      self.samples,
      compile_sample_rate,
    )
  })
  let (cycle_from, cycle_until) = self.cycle_span()
  {
    compile_sample_rate,
    template: self.nodes,
    sources,
    channels: self.channels,
    names: self.names,
    index_map: self.index_map,
    buffers,
    left_buffers,
    right_buffers,
    nodes,
    taps: self.taps,
    cycle_from,
    cycle_until,
    self_values: FixedArray::make(node_count, 0.0),
    self_left_values: FixedArray::make(node_count, 0.0),
    self_right_values: FixedArray::make(node_count, 0.0),
    pan_left_gains: FixedArray::make(node_count, 0.0),
    pan_right_gains: FixedArray::make(node_count, 0.0),
    last_sanitized_count: 0,
  }
}

///|
/// The lane node `index` reads each input from, in input order: the input's
/// own, or for an input closing a cycle, its source's tap lane.
fn GraphProgram::input_lanes(
  self : GraphProgram,
  index : Int32,
) -> Array[Int32] {
  let lanes = self.nodes[index].inputs()
  for edge in self.feedback_edges {
    if edge.1 == index {
      for t in 0..<self.taps.length() {
        if self.taps[t] == edge.0 {
          lanes[edge.2] = self.nodes.length() + t
        }
      }
    }
  }
  lanes
}

///|
/// The nodes from the first that reads a tap lane up to the last tap
/// source, `(0, 0)` without cycles. A tap's readers run before its source.
fn GraphProgram::cycle_span(self : GraphProgram) -> (Int32, Int32) {
  guard !self.taps.is_empty() else { return (0, 0) }
  let from = self.feedback_edges.fold(init=self.nodes.length(), (from, edge) => {
    from.min(edge.1)
  })
  (from, self.taps[self.taps.length() - 1] + 1)
}

///|
/// Compile a declarative terminal-stereo graph into an executable
/// stereo graph, or raise why its topology is rejected.
///
/// Accepts a `AnalyzedGraph` (the runtime exchange boundary per
/// ADR-0010).
pub fn StereoDsp::compile(
  compiled_template : AnalyzedGraph,
  context : DspContext,
) -> StereoDsp raise GraphCompileError {
  let program = build_template_program(compiled_template, context, Stereo)
  StereoDspProgram(program).instantiate()
}

///|
pub fn StereoDsp::compile_raw(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
) -> StereoDsp raise GraphCompileError {
  let program = build_graph_program(nodes, names, context, Stereo)
  StereoDspProgram(program).instantiate()
}

///|
pub fn CompiledGraph::compiled_buffer_capacity(self : CompiledGraph) -> Int32 {
  if self.buffers.is_empty() {
    0
  } else {
    self.buffers[0].length()
  }
}

///|
pub fn Dsp::compiled_buffer_capacity(self : Dsp) -> Int32 {
  self.0.compiled_buffer_capacity()
}

///|
pub fn StereoDsp::compiled_buffer_capacity(self : StereoDsp) -> Int32 {
  self.0.compiled_buffer_capacity()
}

///|
fn visit_graph_node_with_feedback(
  index : Int32,
  nodes : Array[DspNode],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, Int32)],
) -> Unit {
  if marks[index] != 0 {
    return
  }
  marks[index] = 1
  visit_graph_dependencies_with_feedback(
    index, nodes, marks, order, feedback_edges,
  )
  marks[index] = 2
  order.push(index)
}

///|
fn visit_graph_dependencies_with_feedback(
  index : Int32,
  nodes : Array[DspNode],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, Int32)],
) -> Unit {
  for slot, input in nodes[index].inputs() {
    visit_graph_input_with_feedback(
      input, index, slot, nodes, marks, order, feedback_edges,
    )
  }
}

///|
fn visit_graph_input_with_feedback(
  input : Int32,
  target_index : Int32,
  target_slot : Int32,
  nodes : Array[DspNode],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, Int32)],
) -> Unit {
  match marks[input] {
    0 =>
      visit_graph_node_with_feedback(input, nodes, marks, order, feedback_edges)
    1 => feedback_edges.push((input, target_index, target_slot))
    _ => ()
  }
}

///|
fn find_single_output_index(nodes : Array[DspNode]) -> Int32? {
  let mut output_index = -1
  for index = 0; index < nodes.length(); index = index + 1 {
    if nodes[index].kind() is Output {
      if output_index >= 0 {
        return None
      }
      output_index = index
    }
  }
  if output_index >= 0 {
    Some(output_index)
  } else {
    None
  }
}

///|
fn remapped_feedback_edges(
  edges : Array[(Int32, Int32, Int32)],
  remap : FixedArray[Int32],
) -> FixedArray[(Int32, Int32, Int32)] {
  FixedArray::makei(edges.length(), index => {
    let edge = edges[index]
    (remap[edge.0], remap[edge.1], edge.2)
  })
}

///|
fn compiled_block_size(context : DspContext) -> Int32 {
  if context.block_size() > 0 {
    context.block_size()
  } else {
    1
  }
}

///|
