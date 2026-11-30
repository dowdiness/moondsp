///|
/// Shared topology-edit state for both mono and stereo compiled graphs.
///
/// Holds the authoring-order nodes, compile-time parameters, and the
/// hot-swap graph used for block-boundary graph replacement.
priv struct TopologyGraph {
  mut authoring_nodes : Array[DspNode]
  compile_sample_rate : Double
  /// The context the graph was compiled with, which a recompile reuses so it
  /// keeps the sample store (ADR-0026 Decision 2).
  compile_context : DspContext
  hot_swap : HotSwapGraph
}

///|
/// Failure reason for result-typed topology queue APIs.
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
/// Failure reason for result-typed topology queue APIs.
#derive(Debug)
pub(all) enum GraphTopologyQueueError {
  PendingSwap
  InvalidEdit(Int32, GraphTopologyEditError)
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
/// Mono topology-edit wrapper that recompiles authoring nodes and stages the
/// replacement through `HotSwapGraph`.
///
/// This first slice keeps edits narrow and deterministic: only `ReplaceNode`
/// and `RewireInput` frames are supported, plus narrow unary `InsertNode` and
/// `DeleteNode` frames on the mono path. Only one staged topology replacement
/// may be pending at a time.
struct DspTopologyController(TopologyGraph)

///|
/// Build a `TopologyGraph` from a compile+wrap callback.
///
/// WHY a callback instead of an enum: the mono and stereo paths produce
/// different concrete wrappers (`DspHotSwap` vs `StereoDspHotSwap`)
/// that allocate different buffer layouts (mono: old_output/new_output at
/// capacity; stereo: old_left/old_right/new_left/new_right). A callback lets
/// each `from_nodes` caller supply its variant-specific compile+unwrap logic
/// without a `GraphKind` enum and a match inside this function.
fn build_topology_graph(
  nodes : Array[DspNode],
  context : DspContext,
  crossfade_samples : Int32,
  compile_and_wrap : (Array[DspNode], DspContext, Int32) -> HotSwapGraph?,
) -> TopologyGraph? {
  let hot_swap = match compile_and_wrap(nodes, context, crossfade_samples) {
    Some(hs) => hs
    None => return None
  }
  Some({
    authoring_nodes: nodes.copy(),
    compile_sample_rate: context.sample_rate().hz(),
    compile_context: context,
    hot_swap,
  })
}

///|
/// Build a topology-edit wrapper from authoring-order mono nodes.
pub fn DspTopologyController::from_nodes(
  nodes : Array[DspNode],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController? {
  build_topology_graph(nodes, context, crossfade_samples, fn(ns, ctx, xf) {
    match @runtime.Dsp::compile_raw(ns, ctx) {
      Some(compiled) =>
        Some(DspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { DspTopologyController(tg) })
}

///|
/// Apply one runtime control message to the active or in-flight graph.
fn TopologyGraph::apply_control_impl(
  self : TopologyGraph,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  let updated_authoring_nodes = match
    topology_control_updated_nodes_result(
      self.authoring_nodes,
      self.compile_sample_rate,
      [control],
    ) {
    Ok(updated_authoring_nodes) => updated_authoring_nodes
    Err(error) => return Err(error)
  }
  match self.hot_swap.apply_control_impl(control) {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  self.authoring_nodes = updated_authoring_nodes
  Ok(())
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
/// Queue one topology edit for the next hot-swap recompilation.
fn TopologyGraph::queue_topology_edit_impl(
  self : TopologyGraph,
  edit : GraphTopologyEdit,
  compile_fn : (Array[DspNode], DspContext) -> @runtime.CompiledGraph?,
) -> Result[Unit, GraphTopologyQueueError] {
  self.queue_topology_edits_impl([edit], compile_fn)
}

///|
/// Queue an ordered topology-edit batch.
///
/// The batch is transactional: invalid node indices or a recompilation failure
/// reject the whole edit set and leave the current graph unchanged.
fn TopologyGraph::queue_topology_edits_impl(
  self : TopologyGraph,
  edits : Array[GraphTopologyEdit],
  compile_fn : (Array[DspNode], DspContext) -> @runtime.CompiledGraph?,
) -> Result[Unit, GraphTopologyQueueError] {
  match self.hot_swap.state {
    Switching(_) => return Err(GraphTopologyQueueError::PendingSwap)
    Playing(_) => ()
  }
  let edited_nodes = match apply_topology_edits(self.authoring_nodes, edits) {
    Ok(result) => result.nodes()
    Err(failure) =>
      return Err(
        GraphTopologyQueueError::InvalidEdit(failure.edit_index, failure.reason),
      )
  }
  let replacement = match compile_fn(edited_nodes, self.compile_context) {
    Some(replacement) => replacement
    None => return Err(GraphTopologyQueueError::RecompileRejected)
  }
  let active = match self.hot_swap.state {
    Playing(graph) => graph
    Switching(_) => return Err(GraphTopologyQueueError::PendingSwap)
  }
  // Skip state copy after delete operations — authoring indices shift.
  let has_delete = edits
    .iter()
    .any(fn(e) { e is DeleteNode(_) || e is DeleteChain(_) })
  if !has_delete {
    replacement.copy_compatible_runtime_state_from(active)
  }
  match self.hot_swap.queue_swap_impl(replacement) {
    Ok(_) => ()
    Err(error) => return Err(GraphTopologyQueueError::HotSwap(error))
  }
  self.authoring_nodes = edited_nodes
  Ok(())
}

///|
/// Queue one topology edit for the next hot-swap recompilation.
pub fn DspTopologyController::queue_topology_edit(
  self : DspTopologyController,
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_topology_edit_impl(edit, compile_mono_graph)
}

///|
/// Queue an ordered topology-edit batch.
///
/// The batch is transactional: invalid node indices or a recompilation failure
/// reject the whole edit set and leave the current graph unchanged.
pub fn DspTopologyController::queue_topology_edits(
  self : DspTopologyController,
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_topology_edits_impl(edits, compile_mono_graph)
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
/// Terminal-stereo topology-edit wrapper that recompiles authoring nodes and
/// stages the replacement through `HotSwapGraph`.
///
/// Supports the same edit kinds as the mono controller (all six variants
/// of `GraphTopologyEdit`). Only one staged topology replacement may be
/// pending at a time.
struct StereoDspTopologyController(TopologyGraph)

///|
/// Build a topology-edit wrapper from authoring-order terminal-stereo nodes.
pub fn StereoDspTopologyController::from_nodes(
  nodes : Array[DspNode],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController? {
  build_topology_graph(nodes, context, crossfade_samples, fn(ns, ctx, xf) {
    match @runtime.StereoDsp::compile_raw(ns, ctx) {
      Some(compiled) =>
        Some(StereoDspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { StereoDspTopologyController(tg) })
}

///|
/// Queue one topology edit for the next stereo hot-swap recompilation.
pub fn StereoDspTopologyController::queue_topology_edit(
  self : StereoDspTopologyController,
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_topology_edit_impl(edit, compile_stereo_graph)
}

///|
/// Queue an ordered stereo topology-edit batch.
///
/// The batch is transactional: invalid node indices or a recompilation failure
/// reject the whole edit set and leave the current graph unchanged.
pub fn StereoDspTopologyController::queue_topology_edits(
  self : StereoDspTopologyController,
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_topology_edits_impl(edits, compile_stereo_graph)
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
  compile_sample_rate : Double,
  controls : Array[GraphControl],
) -> Result[Array[DspNode], GraphControlError] {
  let updated_nodes = authoring_nodes.copy()
  for control in controls {
    match
      apply_topology_runtime_control_result(
        updated_nodes, compile_sample_rate, control,
      ) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
  }
  Ok(updated_nodes)
}

///|
fn apply_topology_runtime_control_result(
  nodes : Array[DspNode],
  compile_sample_rate : Double,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  match control.kind() {
    @model.GraphControlKind::SetParam => {
      if control.node_index() < 0 || control.node_index() >= nodes.length() {
        return Err(GraphControlError::InvalidNodeIndex(control.node_index()))
      }
      let updated = match
        graph_control_value_result_from_runtime(
          @runtime.updated_model_node_param_result(
            nodes[control.node_index()],
            control.node_index(),
            control.slot(),
            control.value(),
            compile_sample_rate,
          ),
        ) {
        Ok(updated) => updated
        Err(error) => return Err(error)
      }
      nodes[control.node_index()] = updated
      Ok(())
    }
    _ => Ok(())
  }
}

///|
/// Compile helper for mono graphs, returning `CompiledGraph` directly.
fn compile_mono_graph(
  nodes : Array[DspNode],
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.Dsp::compile_raw(nodes, context).map(fn(c) { c.raw_graph() })
}

///|
/// Compile helper for stereo graphs, returning `CompiledGraph` directly.
fn compile_stereo_graph(
  nodes : Array[DspNode],
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.StereoDsp::compile_raw(nodes, context).map(fn(c) { c.raw_graph() })
}
