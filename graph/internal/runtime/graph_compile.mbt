///|
/// An executable DSP graph: its nodes' runtime state and one lane per
/// channel of each node, then of each tap. A tap's lanes are one sample
/// longer: tap `t` holds `taps[t]` one sample late, and an input closing a
/// cycle reads it.
struct CompiledGraph {
  compile_sample_rate : @dsp.SampleRate
  /// The parameters `reset_runtime_state` restores.
  initial : InitialParams
  /// Each compiled node's channel count.
  channels : FixedArray[Channels]
  /// Each optimized node's compiled position.
  compiled_of : FixedArray[Int32]
  lanes : FixedArray[AudioBuffer]
  /// The first lane of each node, then of each tap, then the lane count.
  lane_of : FixedArray[Int32]
  nodes : FixedArray[CompiledNode]
  /// The source of each cycle-closing input, ascending, once each.
  taps : FixedArray[Int32]
  /// The nodes from the first that reads a tap lane up to the last tap
  /// source, which run sample by sample; empty without cycles.
  cycle_from : Int32
  cycle_until : Int32
  /// The loops that go through an `Ago`, which are not among `taps`.
  loops : FixedArray[AgoLoop]
  /// All vibrato nodes in the graph, reset on `gate(..., open=true)`.
  vibratos : FixedArray[@dsp.Vibrato]
  /// Whether the nodes of the cycles run in pieces longer than one sample.
  runs : Bool
  /// Each tap's stateful channel history, matching `Filter` and `Delay`.
  tap_history : FixedArray[ChannelHistory]
  /// Each tap lane's last sample of the previous block.
  held : FixedArray[Float]
  /// The output's first and last channel lanes, one lane for a mono output.
  left : AudioBuffer
  right : AudioBuffer
  /// Prebuilt read-only stereo view over `left` and `right` (0-alloc reads).
  output_view : @dsp.StereoView
  ext_left : AudioBuffer
  ext_right : AudioBuffer
  /// Current signal width published at each first lane (indexed by lane to
  /// match `lanes`), distinct from compiled capacity (`channels`) and stateful
  /// history (`ChannelHistory` on `Filter`, `Delay`, and `tap_history`):
  /// - Capacity (`channels`) allocates one or two lanes at compile time.
  /// - Active width (`active`) is volatile per-run signal width; while Mono,
  ///   stateless stereo-capable nodes and feedback taps skip right-lane writes
  ///   (`Output` still mirrors mono into the right output lane to uphold
  ///   `CompiledGraph::output()`).
  /// - Stateful history (`ChannelHistory::observe`) latches from `Shared` to
  ///   `Independent` on the first Stereo input so stereo tails survive later
  ///   Mono inputs until `reset_runtime_state()` restores `Shared` / `Mono`.
  active : FixedArray[Channels]
  /// How long the output is silent at most while a sound is on its way through
  /// `Ago`s: a block, and all their longest times one after another.
  patience : Int32
  /// Consecutive silent output frames, capped at `patience`.
  mut quiet_frames : Int32
  mut last_sanitized_count : Int32
  /// What `another` is made from.
  program : GraphProgram
}

///|
pub fn CompiledGraph::compile_sample_rate(self : CompiledGraph) -> Double {
  self.compile_sample_rate.hz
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
  let src_l = input.left
  let src_r = input.right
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
  !self.taps.is_empty() || !self.loops.is_empty()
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
///
/// `is_set` says of an optimized node whether a host can change a value of it. With
/// `glides`, no parameter goes to a new value in a step, and not only those that a time
/// ago is calculated from.
pub fn CompiledGraph::compile(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  is_set~ : (Int32) -> Bool,
  glides~ : Bool,
  channels? : Channels,
) -> CompiledGraph raise PatchCompileError {
  build_template_program(
    compiled_template,
    context,
    is_set~,
    glides~,
    channels?,
  ).instantiate()
}

///|
/// Refuse what `compile` would refuse, without its state.
pub fn CompiledGraph::check(
  compiled_template : AnalyzedGraph,
  context : DspContext,
  is_set~ : (Int32) -> Bool,
) -> Unit raise PatchCompileError {
  ignore(build_template_program(compiled_template, context, is_set~))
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
  let runs = self.taps.is_empty() &&
    self.times_are_known &&
    self.closes.contains(true)
  let compiled : Array[CompiledNode] = Array(capacity=node_count)
  for index in 0..<node_count {
    compiled.push(
      compile_node(
        self.nodes[index],
        self.channels[index],
        self.rates,
        self.input_lanes(index),
        compiled,
        lanes,
        lane_of[index],
        self.samples,
        compile_sample_rate,
        ext_left,
        ext_right,
        block_size,
        self.glides[index],
        loops=self.closes[index],
        runs~,
        can_grow=self.can_grow[index],
      ),
    )
  }
  let nodes = FixedArray::from_array(compiled)
  let loops = FixedArray::from_array(
    [
      for node in nodes if node is Ago(input~, time~, loops=true, ago~, ..) => {
        AgoLoop::{ ago, time, input, }
      }
    ],
  )
  let vibratos = FixedArray::from_array(
    [
      for node in nodes if node is Vibrato(vibrato~) => vibrato
    ],
  )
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
    loops,
    vibratos,
    runs,
    tap_history: FixedArray::make(self.taps.length(), ChannelHistory::Shared),
    held: FixedArray::make(lane_count - tap_lanes, 0.0),
    left,
    right,
    output_view,
    ext_left,
    ext_right,
    active: FixedArray::make(lane_count, Channels::Mono),
    patience: self.patience(),
    quiet_frames: 0,
    last_sanitized_count: 0,
    program: self,
  }
}

///|
/// Another graph as `compile` gave this one, without working it out again. It starts from
/// the parameters of the template, and the two share no state.
pub fn CompiledGraph::another(self : CompiledGraph) -> CompiledGraph {
  self.program.instantiate()
}

///|
fn GraphProgram::patience(self : GraphProgram) -> Int32 {
  let mut samples = self.block_size.to_double()
  for node in self.nodes {
    match node {
      Ago(longest~, ..) => samples += (longest * self.sample_rate.hz).ceil()
      Comb(_) =>
        samples += (self.sample_rate.hz / @dsp.COMB_MIN_PITCH_HZ).ceil()
      _ => ()
    }
  }
  samples.min(2147483647.0).to_int()
}

///|
/// The first lane node `index` reads each input from, in input order: the
/// input's own, or for an input closing a cycle, its source's tap's.
fn slot_index(slot : InputSlot) -> Int32 {
  match slot {
    Input0 => 0
    Input1 => 1
    Input2 => 2
    Input3 => 3
  }
}

///|
fn GraphProgram::input_lanes(
  self : GraphProgram,
  index : Int32,
) -> FixedArray[Int32] {
  let lanes : FixedArray[Int32] = [-1, -1, -1, -1]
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
    lanes[slot_index(slot)] = self.lane_of[source]
  })
  lanes
}

///|
/// The nodes from the first that reads a tap lane up to the last tap
/// source, `(0, 0)` without cycles. A tap's readers run before its source, and an
/// `Ago` that closes a loop before its input.
fn GraphProgram::cycle_span(self : GraphProgram) -> (Int32, Int32) {
  let mut from = self.nodes.length()
  let mut until = 0
  for edge in self.feedback_edges {
    from = from.min(edge.1)
    until = until.max(edge.0 + 1)
  }
  for index, node in self.nodes {
    if self.closes[index] && node is Ago(input~, ..) {
      from = from.min(index)
      until = until.max(input + 1)
    }
  }
  if until == 0 {
    (0, 0)
  } else {
    (from, until)
  }
}

///|
pub fn CompiledGraph::compiled_buffer_capacity(self : CompiledGraph) -> Int32 {
  self.lanes[0].length()
}

///|
/// A node whose inputs are being visited, and which one comes next.
priv struct VisitedNode {
  index : Int32
  inputs : Array[(InputSlot, Int32)]
  mut next : Int32
}

///|
/// Append the nodes that `root` reads to `order`, each after its inputs, then
/// `root`. The path is kept in an array: a graph can be deeper than the stack
/// of a browser. An `Ago` that closes a loop does not wait for its input.
fn visit_graph_node_with_feedback(
  root : Int32,
  nodes : Array[DspNode[Int32]],
  loops : AgoLoops,
  marks : FixedArray[Int32],
  order : Array[Int32],
  feedback_edges : Array[(Int32, Int32, InputSlot)],
) -> Unit {
  guard marks[root] == 0 else { return }
  let path : Array[VisitedNode] = []
  let enter = index => {
    marks[index] = 1
    let inputs = []
    nodes[index].each_input((slot, input) => {
      if !(slot is Input0 && loops.closes[index]) {
        inputs.push((slot, input))
      }
    })
    path.push({ index, inputs, next: 0, })
  }
  enter(root)
  while path.last() is Some(node) {
    if node.next < node.inputs.length() {
      let (slot, input) = node.inputs[node.next]
      node.next += 1
      match marks[input] {
        0 => enter(input)
        1 => feedback_edges.push((input, node.index, slot))
        _ => ()
      }
    } else {
      marks[node.index] = 2
      order.push(node.index)
      ignore(path.pop())
    }
  }
}

///|
/// The nodes that an output needs, each after its inputs, but for those that close a loop.
priv struct GraphOrder {
  order : Array[Int32]
  feedback_edges : Array[(Int32, Int32, InputSlot)]
  /// 0 for each node that the output does not need.
  marks : FixedArray[Int32]
}

///|
fn GraphOrder::GraphOrder(
  nodes : Array[DspNode[Int32]],
  loops : AgoLoops,
  output : Int32,
) -> GraphOrder {
  let marks = FixedArray::make(nodes.length(), 0)
  let order : Array[Int32] = []
  let feedback_edges : Array[(Int32, Int32, InputSlot)] = []
  let visit = root => {
    visit_graph_node_with_feedback(
      root, nodes, loops, marks, order, feedback_edges,
    )
  }
  let reachable = FixedArray::make(nodes.length(), false)
  @model.mark_reachable(nodes, reachable, output)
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
  visit(output)
  { order, feedback_edges, marks, }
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
