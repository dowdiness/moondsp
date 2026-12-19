///|
/// An executable DSP graph: its nodes' runtime state and one lane per
/// channel of each node, then of each tap. A tap's lanes are one sample
/// longer: tap `t` holds `taps[t]` one sample late, and an input closing a
/// cycle reads it.
pub struct CompiledGraph {
  priv compile_sample_rate : @dsp.SampleRate
  /// The parameters `reset_runtime_state` restores.
  priv initial : InitialParams
  /// Each compiled node's channel count.
  priv channels : FixedArray[Channels]
  /// Each optimized node's compiled position.
  priv compiled_of : FixedArray[Int32]
  priv lanes : FixedArray[AudioBuffer]
  /// The first lane of each node, then of each tap, then the lane count.
  priv lane_of : FixedArray[Int32]
  priv nodes : FixedArray[CompiledNode]
  /// The source of each cycle-closing input, ascending, once each.
  priv taps : FixedArray[Int32]
  /// The nodes from the first that reads a tap lane up to the last tap
  /// source, which run sample by sample; empty without cycles.
  priv cycle_from : Int32
  priv cycle_until : Int32
  /// Each tap's stateful channel history, matching `Biquad` and `Delay`.
  priv tap_history : FixedArray[ChannelHistory]
  /// Each tap lane's last sample of the previous block.
  priv held : FixedArray[Float]
  /// The output's first and last channel lanes, one lane for a mono output.
  priv left : AudioBuffer
  priv right : AudioBuffer
  /// Prebuilt read-only stereo view over `left` and `right` (0-alloc reads).
  priv output_view : @dsp.StereoView
  priv ext_left : AudioBuffer
  priv ext_right : AudioBuffer
  /// Current signal width published at each first lane (indexed by lane to
  /// match `lanes`), distinct from compiled capacity (`channels`) and stateful
  /// history (`ChannelHistory` on `Biquad`, `Delay`, and `tap_history`):
  /// - Capacity (`channels`) allocates one or two lanes at compile time.
  /// - Active width (`active`) is volatile per-run signal width; while Mono,
  ///   stateless stereo-capable nodes and feedback taps skip right-lane writes
  ///   (`Output` still mirrors mono into the right output lane to uphold
  ///   `CompiledGraph::output()`).
  /// - Stateful history (`ChannelHistory::observe`) latches from `Shared` to
  ///   `Independent` on the first Stereo input so stereo tails survive later
  ///   Mono inputs until `reset_runtime_state()` restores `Shared` / `Mono`.
  priv active : FixedArray[Channels]
  /// Consecutive silent output frames, capped at one configured block.
  priv mut quiet_frames : Int32
  priv mut last_sanitized_count : Int32
}

///|
pub fn CompiledGraph::compile_sample_rate(self : CompiledGraph) -> Double {
  self.compile_sample_rate.hz()
}

///|
/// The output's channel count.
pub fn CompiledGraph::channels(self : CompiledGraph) -> Channels {
  self.channels[self.nodes.length() - 1]
}

///|
pub fn CompiledGraph::rendered_channels(self : CompiledGraph) -> Channels {
  self.active[self.lane_of[self.nodes.length() - 1]]
}

///|
/// The output's channel 0 as the last block rendered it.
pub fn CompiledGraph::left(self : CompiledGraph) -> AudioBuffer {
  self.left
}

///|
/// The output's channel 1 as the last block rendered it; for a mono output,
/// the buffer `left` gives.
pub fn CompiledGraph::right(self : CompiledGraph) -> AudioBuffer {
  self.right
}

///|
/// Read-only stereo view of the output lanes (zero allocations).
pub fn CompiledGraph::output(self : CompiledGraph) -> @dsp.StereoView {
  self.output_view
}

///|
/// Copy `input` samples into the graph's external input buffer (zero allocations).

///|
/// Copy `frames` samples from `left` and `right` into the graph's external input
/// buffer without allocating a view object.
pub fn CompiledGraph::set_external_input_buffers(
  self : CompiledGraph,
  left : AudioBuffer,
  right : AudioBuffer,
  frames : Int32,
) -> Unit {
  if frames <= 0 || frames > self.ext_left.length() {
    return
  }
  for i in 0..<frames {
    self.ext_left.set(i, left.get(i))
    self.ext_right.set(i, right.get(i))
  }
}

///|
pub fn CompiledGraph::set_external_input(
  self : CompiledGraph,
  input : @dsp.StereoView,
) -> Unit {
  let n = input.length()
  if n <= 0 || n > self.ext_left.length() {
    return
  }
  let src_l = input.left()
  let src_r = input.right()
  for i in 0..<n {
    self.ext_left.set(i, src_l[i])
    self.ext_right.set(i, src_r[i])
  }
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call. Returns 0 if output was clean.
pub fn CompiledGraph::last_sanitized_count(self : CompiledGraph) -> Int32 {
  self.last_sanitized_count
}

///|
/// True when the compiled graph has a cycle, whose nodes render sample by
/// sample.
pub fn CompiledGraph::has_feedback_edges(self : CompiledGraph) -> Bool {
  !self.taps.is_empty()
}

///|
/// Compile a declarative graph into an executable buffer graph, or raise
/// why its topology is rejected (no reachable `Output`, an invalid feedback
/// cycle, an input with the wrong channel count). Given `channels`, an
/// output with another channel count is rejected; omitted, the output's
/// channel count is inferred.
///
/// Accepts a `AnalyzedGraph` (the runtime exchange boundary per
/// ADR-0010). Produce the input via `AnalyzedGraph::analyze(entries)`,
/// which positions a document's named nodes.
pub fn CompiledGraph::compile(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  channels? : Channels,
) -> CompiledGraph raise PatchCompileError {
  build_template_program(compiled_template, context, channels?).instantiate()
}

///|
/// Allocate independent execution state from an already checked graph program.
fn GraphProgram::instantiate(self : GraphProgram) -> CompiledGraph {
  let node_count = self.nodes.length()
  let block_size = self.block_size
  let compile_sample_rate = self.sample_rate
  let lane_of = self.lane_of
  let tap_lanes = lane_of[node_count]
  let lane_count = lane_of[lane_of.length() - 1]
  let lanes = FixedArray::makei(lane_count, lane => {
    AudioBuffer::filled(
      if lane < tap_lanes {
        block_size
      } else {
        block_size + 1
      },
    )
  })
  let mut has_ext_input = false
  for node in self.nodes {
    if node is ExternalInput(_) {
      has_ext_input = true
      break
    }
  }
  let ext_len = if has_ext_input { block_size } else { 0 }
  let ext_left = AudioBuffer::filled(ext_len)
  let ext_right = AudioBuffer::filled(ext_len)
  let nodes = FixedArray::makei(node_count, index => {
    compile_node(
      self.nodes[index],
      self.channels[index],
      self.rates,
      self.input_lanes(index),
      lanes,
      lane_of[index],
      self.samples,
      compile_sample_rate,
      ext_left,
      ext_right,
    )
  })
  let (cycle_from, cycle_until) = self.cycle_span()
  let output = lane_of[node_count - 1]
  let left = lanes[output]
  let right = lanes[output + self.channels[node_count - 1].width() - 1]
  let output_view = @dsp.StereoView(left=left.view(), right=right.view()) catch {
    _ => abort("CompiledGraph: output lanes share block_size")
  }
  {
    compile_sample_rate,
    initial: InitialParams(self.nodes),
    channels: self.channels,
    compiled_of: self.compiled_of,
    lanes,
    lane_of,
    nodes,
    taps: self.taps,
    cycle_from,
    cycle_until,
    tap_history: FixedArray::make(self.taps.length(), ChannelHistory::Shared),
    held: FixedArray::make(lane_count - tap_lanes, 0.0),
    left,
    right,
    output_view,
    ext_left,
    ext_right,
    active: FixedArray::make(lane_count, Channels::Mono),
    quiet_frames: 0,
    last_sanitized_count: 0,
  }
}

///|
/// The first lane node `index` reads each input from, in input order: the
/// input's own, or for an input closing a cycle, its source's tap's.
fn GraphProgram::input_lanes(
  self : GraphProgram,
  index : Int32,
) -> Array[Int32] {
  let lanes = []
  self.nodes[index].each_input((slot, input) => {
    let mut source = input
    for (from, to, edge_slot) in self.feedback_edges {
      if to == index && edge_slot == slot {
        for t in 0..<self.taps.length() {
          if self.taps[t] == from {
            source = self.nodes.length() + t
          }
        }
      }
    }
    lanes.push(self.lane_of[source])
  })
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
pub fn CompiledGraph::compiled_buffer_capacity(self : CompiledGraph) -> Int32 {
  self.lanes[0].length()
}

///|
fn visit_graph_node_with_feedback(
  index : Int32,
  nodes : Array[DspNode[Int32]],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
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
  nodes : Array[DspNode[Int32]],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
) -> Unit {
  nodes[index].each_input((slot, input) => {
    visit_graph_input_with_feedback(
      input, index, slot, nodes, marks, order, feedback_edges,
    )
  })
}

///|
fn visit_graph_input_with_feedback(
  input : Int32,
  target_index : Int32,
  target_slot : InputSlot,
  nodes : Array[DspNode[Int32]],
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
) -> Unit {
  match marks[input] {
    0 =>
      visit_graph_node_with_feedback(input, nodes, marks, order, feedback_edges)
    1 => feedback_edges.push((input, target_index, target_slot))
    _ => ()
  }
}

///|
fn find_single_output_index(nodes : Array[DspNode[Int32]]) -> Int32? {
  let mut output_index : Int32? = None
  for index = 0; index < nodes.length(); index = index + 1 {
    if nodes[index].kind() is Output {
      if output_index is Some(_) {
        return None
      }
      output_index = Some(index)
    }
  }
  output_index
}

///|
fn remapped_feedback_edges(
  edges : Array[(Int32, Int32, InputSlot)],
  remap : FixedArray[Int32],
) -> FixedArray[(Int32, Int32, InputSlot)] {
  FixedArray::makei(edges.length(), index => {
    let edge = edges[index]
    (remap[edge.0], remap[edge.1], edge.2)
  })
}

///|
