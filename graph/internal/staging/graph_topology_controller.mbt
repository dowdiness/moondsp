///|
/// Shared topology state for both mono and stereo compiled graphs: the
/// hot-swap graph used for block-boundary graph replacement.
priv struct TopologyGraph {
  /// The context the graph was compiled with, which a recompile reuses so it
  /// keeps the sample store (ADR-0026 Decision 2).
  compile_context : DspContext
  hot_swap : HotSwapGraph
}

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
/// Mono topology controller: compiles analyzed graphs and stages each
/// replacement through `HotSwapGraph`. Only one staged replacement may be
/// pending at a time.
struct DspTopologyController(TopologyGraph)

///|
/// Build a `TopologyGraph` from a compile+wrap callback.
///
/// WHY a callback instead of an enum: the mono and stereo paths produce
/// different concrete wrappers (`DspHotSwap` vs `StereoDspHotSwap`)
/// that allocate different buffer layouts. A callback lets each `compile`
/// caller supply its variant-specific compile+unwrap logic.
fn build_topology_graph(
  graph : @template.AnalyzedGraph,
  context : DspContext,
  crossfade_samples : Int32,
  compile_and_wrap : (@template.AnalyzedGraph, DspContext, Int32) -> HotSwapGraph?,
) -> TopologyGraph? {
  compile_and_wrap(graph, context, crossfade_samples).map(hot_swap => TopologyGraph::{
    compile_context: context,
    hot_swap,
  })
}

///|
/// Build a mono topology controller playing `graph`.
pub fn DspTopologyController::compile(
  graph : @template.AnalyzedGraph,
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController? {
  build_topology_graph(graph, context, crossfade_samples, fn(g, ctx, xf) {
    match @runtime.Dsp::compile(g, ctx) {
      Some(compiled) =>
        Some(DspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { DspTopologyController(tg) })
}

///|
/// Queue `graph` for the next block boundary. Each node
/// whose name and kind survive continues its state. On error the current
/// graph is unchanged.
fn TopologyGraph::queue_replacement_impl(
  self : TopologyGraph,
  graph : @template.AnalyzedGraph,
  compile_fn : (@template.AnalyzedGraph, DspContext) -> @runtime.CompiledGraph?,
) -> Result[Unit, GraphTopologyQueueError] {
  let active = match self.hot_swap.state {
    Switching(_) => return Err(GraphTopologyQueueError::PendingSwap)
    Playing(active) => active
  }
  let replacement = match compile_fn(graph, self.compile_context) {
    Some(replacement) => replacement
    None => return Err(GraphTopologyQueueError::RecompileRejected)
  }
  replacement.copy_compatible_runtime_state_from(active)
  match self.hot_swap.queue_swap_impl(replacement) {
    Ok(_) => Ok(())
    Err(error) => Err(GraphTopologyQueueError::HotSwap(error))
  }
}

///|
/// Queue `graph` for the next block boundary.
pub fn DspTopologyController::queue_replacement(
  self : DspTopologyController,
  graph : @template.AnalyzedGraph,
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_replacement_impl(graph, compile_mono_graph)
}

///|
pub fn DspTopologyController::apply_control(
  self : DspTopologyController,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.hot_swap.apply_control_impl(control)
}

///|
pub fn DspTopologyController::apply_controls(
  self : DspTopologyController,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.hot_swap.apply_controls_impl(controls)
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
/// Build a terminal-stereo topology controller playing `graph`.
pub fn StereoDspTopologyController::compile(
  graph : @template.AnalyzedGraph,
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController? {
  build_topology_graph(graph, context, crossfade_samples, fn(g, ctx, xf) {
    match @runtime.StereoDsp::compile(g, ctx) {
      Some(compiled) =>
        Some(StereoDspHotSwap::from_graph(compiled, crossfade_samples=xf).0)
      None => None
    }
  }).map(fn(tg) { StereoDspTopologyController(tg) })
}

///|
/// Queue `graph` for the next block boundary.
pub fn StereoDspTopologyController::queue_replacement(
  self : StereoDspTopologyController,
  graph : @template.AnalyzedGraph,
) -> Result[Unit, GraphTopologyQueueError] {
  self.0.queue_replacement_impl(graph, compile_stereo_graph)
}

///|
pub fn StereoDspTopologyController::apply_control(
  self : StereoDspTopologyController,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.hot_swap.apply_control_impl(control)
}

///|
pub fn StereoDspTopologyController::apply_controls(
  self : StereoDspTopologyController,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.hot_swap.apply_controls_impl(controls)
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
fn compile_mono_graph(
  graph : @template.AnalyzedGraph,
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.Dsp::compile(graph, context).map(fn(c) { c.raw_graph() })
}

///|
fn compile_stereo_graph(
  graph : @template.AnalyzedGraph,
  context : DspContext,
) -> @runtime.CompiledGraph? {
  @runtime.StereoDsp::compile(graph, context).map(fn(c) { c.raw_graph() })
}
