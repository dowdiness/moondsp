///|
/// Why a topology edit batch cannot be queued.
#derive(Debug)
pub(all) enum GraphTopologyQueueError {
  PendingSwap
  InvalidEdit(GraphDocumentError)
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
fn graph_topology_queue_error_from_staging(
  error : @staging.GraphTopologyQueueError,
) -> GraphTopologyQueueError {
  match error {
    PendingSwap => PendingSwap
    RecompileRejected => RecompileRejected
    HotSwap(error) => HotSwap(hot_swap_queue_error_from_staging(error))
  }
}

///|
/// The document `edits` make of `document`, or why they cannot apply.
fn edited_document(
  document : @authoring.GraphDocument,
  edits : Array[GraphTopologyEdit],
) -> Result[@authoring.GraphDocument, GraphTopologyQueueError] {
  let current : GraphDocument = { raw: document, }
  Ok(current.edit(edits).raw) catch {
    error => Err(InvalidEdit(error))
  }
}

///|
/// Mono graph whose topology edits recompile it and cross over through the
/// internal hot-swap graph, continuing each surviving node's state.
pub struct DspTopologyController {
  priv raw : @staging.DspTopologyController
  /// The document the graph plays, with the values controls have set.
  priv mut document : @authoring.GraphDocument
}

///|
pub fn DspTopologyController::from_document(
  document : GraphDocument,
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController? {
  let document = document.raw.copy()
  @staging.DspTopologyController::compile(
    document.analyze(),
    context,
    crossfade_samples~,
  ).map(raw => DspTopologyController::{ raw, document, })
}

///|
/// Queue one topology edit for the next block boundary.
pub fn DspTopologyController::queue_topology_edit(
  self : DspTopologyController,
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch for the next block boundary. The
/// batch is transactional: an edit that cannot apply or a recompilation
/// failure rejects the whole batch and leaves the current graph unchanged.
pub fn DspTopologyController::queue_topology_edits(
  self : DspTopologyController,
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  let edited = match edited_document(self.document, edits) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  match self.raw.queue_replacement(edited.analyze()) {
    Ok(_) => {
      self.document = edited
      Ok(())
    }
    Err(error) => Err(graph_topology_queue_error_from_staging(error))
  }
}

///|
/// Process one block through the active or crossfading mono graph.
pub fn DspTopologyController::process(
  self : DspTopologyController,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.raw.process(context, output)
}

///|
/// Terminal-stereo counterpart of `DspTopologyController`.
pub struct StereoDspTopologyController {
  priv raw : @staging.StereoDspTopologyController
  priv mut document : @authoring.GraphDocument
}

///|
pub fn StereoDspTopologyController::from_document(
  document : GraphDocument,
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController? {
  let document = document.raw.copy()
  @staging.StereoDspTopologyController::compile(
    document.analyze(),
    context,
    crossfade_samples~,
  ).map(raw => StereoDspTopologyController::{ raw, document, })
}

///|
/// Queue one topology edit for the next block boundary.
pub fn StereoDspTopologyController::queue_topology_edit(
  self : StereoDspTopologyController,
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch; see
/// `DspTopologyController::queue_topology_edits`.
pub fn StereoDspTopologyController::queue_topology_edits(
  self : StereoDspTopologyController,
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  let edited = match edited_document(self.document, edits) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  match self.raw.queue_replacement(edited.analyze()) {
    Ok(_) => {
      self.document = edited
      Ok(())
    }
    Err(error) => Err(graph_topology_queue_error_from_staging(error))
  }
}

///|
/// Process one block through the active or crossfading stereo graph.
pub fn StereoDspTopologyController::process(
  self : StereoDspTopologyController,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.raw.process(context, left_output, right_output)
}
