///|
/// Shared topology-edit state for both mono and stereo compiled graphs.
///
/// Holds the named authoring-order nodes, compile-time parameters, and the
/// hot-swap graph used for block-boundary graph replacement.
priv struct TopologyGraph {
  mut authoring_nodes : Array[DspNode]
  mut names : FixedArray[String]
  compile_sample_rate : Double
  /// The context the graph was compiled with, which a recompile reuses so it
  /// keeps the sample store (ADR-0026 Decision 2).
  compile_context : DspContext
  hot_swap : HotSwapGraph
}

///|
/// Why an edit cannot apply, with authoring positions of the edited graph.
#derive(Debug)
pub(all) enum GraphTopologyEditError {
  InvalidNodeIndex(Int32)
  InvalidSourceIndex(Int32)
  UnsupportedInputSlot(Int32, GraphTopologyInputSlot, DspNodeKind)
  UnsupportedInsertTemplate(DspNodeKind)
  EmptyInsertChain
  UnsupportedChainNode(Int32, DspNodeKind)
  InvalidDeleteRange(Int32, Int32)
  ReplacementSourceInDeletedRange(Int32)
  DeleteNodeRequiresUnary(Int32, DspNodeKind)
  DeleteNodeRequiresSingleConsumer(Int32)
  DeleteNodeConsumerMismatch(Int32, Int32)
  DeleteChainRequiresUnary(Int32, DspNodeKind)
  DeleteChainRequiresSingleConsumer(Int32)
  DeleteChainConsumerMismatch(Int32, Int32, Int32)
}

///|
pub extend GraphTopologyEditError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphTopologyEditError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphTopologyEditError with Show::{to_string, output}

///|
/// Why a replacement graph cannot be queued.
#derive(Debug)
pub(all) enum GraphTopologyQueueError {
  PendingSwap
  RecompileRejected
  HotSwap(HotSwapQueueError)
}

///|
pub extend GraphTopologyQueueError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphTopologyQueueError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphTopologyQueueError with Show::{to_string, output}

///|
/// Mono topology controller: recompiles named authoring nodes and stages the
/// replacement through `HotSwapGraph`. Only one staged replacement may be
/// pending at a time.
struct DspTopologyController(TopologyGraph)

///|
/// Build a `TopologyGraph` from a compile+wrap callback.
///
/// WHY a callback instead of an enum: the mono and stereo paths produce
/// different concrete wrappers (`DspHotSwap` vs `StereoDspHotSwap`)
/// that allocate different buffer layouts. A callback lets each `from_nodes`
/// caller supply its variant-specific compile+unwrap logic.
fn build_topology_graph(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
  crossfade_samples : Int32,
  compile_and_wrap : (Array[DspNode], FixedArray[String], DspContext, Int32) -> HotSwapGraph?,
) -> TopologyGraph? {
  let hot_swap = match
    compile_and_wrap(nodes, names, context, crossfade_samples) {
    Some(hs) => hs
    None => return None
  }
  Some({
    authoring_nodes: nodes.copy(),
    names,
    compile_sample_rate: context.sample_rate().hz(),
    compile_context: context,
    hot_swap,
  })
}

///|
/// Build a topology controller from authoring-order mono nodes; `names[i]`
/// names `nodes[i]`.
pub fn DspTopologyController::from_nodes(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController? {
  build_topology_graph(nodes, names, context, crossfade_samples, fn(
    ns,
    names,
    ctx,
    xf,
  ) {
    match @runtime.Dsp::compile_raw(ns, names, ctx) {
      Some(compiled) =>
        Some(DspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { DspTopologyController(tg) })
}

///|
/// The authoring nodes as the controls applied so far left them.
pub fn DspTopologyController::authoring_nodes(
  self : DspTopologyController,
) -> Array[DspNode] {
  self.0.authoring_nodes.copy()
}

///|
/// Apply one runtime control message to the active or in-flight graph.
fn TopologyGraph::apply_control_impl(
  self : TopologyGraph,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.apply_controls_impl([control])
}

///|
/// Apply a batch of runtime control messages to the active or in-flight graph.
fn TopologyGraph::apply_controls_impl(
  self : TopologyGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  let updated_authoring_nodes = match
    topology_control_updated_nodes_result(
      self.authoring_nodes,
      self.names,
      self.compile_sample_rate,
      controls,
    ) {
    Ok(updated_authoring_nodes) => updated_authoring_nodes
    Err(error) => return Err(error)
  }
  match self.hot_swap.apply_controls_impl(controls) {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  self.authoring_nodes = updated_authoring_nodes
  Ok(())
}

///|
/// Queue the named replacement nodes for the next block boundary. Each node
/// whose name and kind survive continues its state. On error the current
/// graph is unchanged.
fn TopologyGraph::queue_replacement_impl(
  self : TopologyGraph,
  nodes : Array[DspNode],
  names : FixedArray[String],
  compile_fn : (Array[DspNode], FixedArray[String], DspContext) -> @runtime.CompiledGraph?,
) -> Result[Unit, GraphTopologyQueueError] {
  let active = match self.hot_swap.state {
    Switching(_) => return Err(GraphTopologyQueueError::PendingSwap)
    Playing(graph) => graph
  }
  let replacement = match compile_fn(nodes, names, self.compile_context) {
    Some(replacement) => replacement
    None => return Err(GraphTopologyQueueError::RecompileRejected)
  }
  replacement.copy_compatible_runtime_state_from(active)
  match self.hot_swap.queue_swap_impl(replacement) {
    Ok(_) => ()
    Err(error) => return Err(GraphTopologyQueueError::HotSwap(error))
  }
  self.authoring_nodes = nodes.copy()
  self.names = names
  Ok(())
}

///|
/// Queue the named replacement nodes for the next block boundary.
pub fn DspTopologyController::queue_replacement(
  self : DspTopologyController,
  nodes : Array[DspNode],
  names : FixedArray[String],
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_replacement_impl(nodes, names, compile_mono_graph)
}

///|
pub fn DspTopologyController::apply_control(
  self : DspTopologyController,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.apply_control_impl(control)
}

///|
pub fn DspTopologyController::apply_controls(
  self : DspTopologyController,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
/// Process one block through the active or crossfading mono graph.
pub fn DspTopologyController::process(
  self : DspTopologyController,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  DspHotSwap(self.0.hot_swap).process(context, output)
}

///|
/// Terminal-stereo topology controller; see `DspTopologyController`.
struct StereoDspTopologyController(TopologyGraph)

///|
/// Build a topology controller from authoring-order terminal-stereo nodes;
/// `names[i]` names `nodes[i]`.
pub fn StereoDspTopologyController::from_nodes(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController? {
  build_topology_graph(nodes, names, context, crossfade_samples, fn(
    ns,
    names,
    ctx,
    xf,
  ) {
    match @runtime.StereoDsp::compile_raw(ns, names, ctx) {
      Some(compiled) =>
        Some(StereoDspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { StereoDspTopologyController(tg) })
}

///|
/// The authoring nodes as the controls applied so far left them.
pub fn StereoDspTopologyController::authoring_nodes(
  self : StereoDspTopologyController,
) -> Array[DspNode] {
  self.0.authoring_nodes.copy()
}

///|
/// Queue the named replacement nodes for the next block boundary.
pub fn StereoDspTopologyController::queue_replacement(
  self : StereoDspTopologyController,
  nodes : Array[DspNode],
  names : FixedArray[String],
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_replacement_impl(nodes, names, compile_stereo_graph)
}

///|
pub fn StereoDspTopologyController::apply_control(
  self : StereoDspTopologyController,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.apply_control_impl(control)
}

///|
pub fn StereoDspTopologyController::apply_controls(
  self : StereoDspTopologyController,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
/// Process one block through the active or crossfading stereo graph.
pub fn StereoDspTopologyController::process(
  self : StereoDspTopologyController,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  StereoDspHotSwap(self.0.hot_swap).process(context, left_output, right_output)
}

///|
fn topology_control_updated_nodes_result(
  authoring_nodes : Array[DspNode],
  names : FixedArray[String],
  compile_sample_rate : Double,
  controls : Array[GraphControl],
) -> Result[Array[DspNode], GraphControlError] {
  let updated_nodes = authoring_nodes.copy()
  for control in controls {
    guard control.kind() is SetParam else { continue }
    let name = control.node()
    let position = @model.name_position(names, name)
    guard position >= 0 else {
      return Err(GraphControlError::UnknownNode(name))
    }
    match
      graph_control_value_result_from_runtime(
        @runtime.updated_model_node_param_result(
          updated_nodes[position],
          name,
          control.slot(),
          control.value(),
          compile_sample_rate,
        ),
      ) {
      Ok(updated) => updated_nodes[position] = updated
      Err(error) => return Err(error)
    }
  }
  Ok(updated_nodes)
}

///|
fn compile_mono_graph(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.Dsp::compile_raw(nodes, names, context).map(fn(c) { c.raw_graph() })
}

///|
fn compile_stereo_graph(
  nodes : Array[DspNode],
  names : FixedArray[String],
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.StereoDsp::compile_raw(nodes, names, context).map(fn(c) {
    c.raw_graph()
  })
}
