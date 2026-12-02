///|
/// Why a topology edit cannot apply to a document.
#derive(Debug)
pub(all) enum GraphTopologyEditError {
  UnsupportedInputSlot(String, GraphTopologyInputSlot, DspNodeKind)
  UnsupportedInsertTemplate(DspNodeKind)
  EmptyInsertChain
  /// The chain's `Int32`-th node is not unary.
  UnsupportedChainNode(Int32, DspNodeKind)
  InvalidDeleteRange(String, String)
  ReplacementSourceInDeletedRange(String)
  DeleteNodeRequiresUnary(String, DspNodeKind)
  DeleteNodeRequiresSingleConsumer(String)
  DeleteNodeConsumerMismatch(String, String)
  DeleteChainRequiresUnary(String, DspNodeKind)
  DeleteChainRequiresSingleConsumer(String)
  DeleteChainConsumerMismatch(String, String, String)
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
/// `error`, whose positions are those of a document named `names`.
fn graph_topology_edit_error_from_staging(
  error : @staging.GraphTopologyEditError,
  names : FixedArray[String],
) -> GraphTopologyEditError {
  match error {
    // Every node an edit addresses is looked up by name first.
    InvalidNodeIndex(_) | InvalidSourceIndex(_) =>
      abort("named edits address existing nodes")
    UnsupportedInputSlot(index, slot, kind) =>
      UnsupportedInputSlot(
        names[index],
        graph_topology_input_slot_from_staging(slot),
        dsp_node_kind_from_model(kind),
      )
    UnsupportedInsertTemplate(kind) =>
      UnsupportedInsertTemplate(dsp_node_kind_from_model(kind))
    EmptyInsertChain => EmptyInsertChain
    UnsupportedChainNode(index, kind) =>
      UnsupportedChainNode(index, dsp_node_kind_from_model(kind))
    InvalidDeleteRange(start, end) =>
      InvalidDeleteRange(names[start], names[end])
    ReplacementSourceInDeletedRange(index) =>
      ReplacementSourceInDeletedRange(names[index])
    DeleteNodeRequiresUnary(index, kind) =>
      DeleteNodeRequiresUnary(names[index], dsp_node_kind_from_model(kind))
    DeleteNodeRequiresSingleConsumer(index) =>
      DeleteNodeRequiresSingleConsumer(names[index])
    DeleteNodeConsumerMismatch(consumer, retarget) =>
      DeleteNodeConsumerMismatch(names[consumer], names[retarget])
    DeleteChainRequiresUnary(index, kind) =>
      DeleteChainRequiresUnary(names[index], dsp_node_kind_from_model(kind))
    DeleteChainRequiresSingleConsumer(index) =>
      DeleteChainRequiresSingleConsumer(names[index])
    DeleteChainConsumerMismatch(index, consumer, expected) =>
      DeleteChainConsumerMismatch(
        names[index],
        names[consumer],
        names[expected],
      )
  }
}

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
/// Mono graph whose topology edits recompile it and cross over through the
/// internal hot-swap graph, continuing each surviving node's state.
pub struct DspTopologyController {
  priv raw : @staging.DspTopologyController
  priv mut document : @authoring.GraphDocument
}

///|
pub fn DspTopologyController::from_document(
  document : GraphDocument,
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController? {
  let raw = document.raw
  @staging.DspTopologyController::from_nodes(
    raw.nodes(),
    raw.names(),
    context,
    crossfade_samples~,
  ).map(controller => { raw: controller, document: raw, })
}

///|
/// The document after `edits`, from the current one with the values
/// controls have set.
fn edited_document(
  document : @authoring.GraphDocument,
  current_nodes : Array[@model.DspNode],
  edits : Array[GraphTopologyEdit],
) -> Result[@authoring.GraphDocument, GraphTopologyQueueError] {
  let current : GraphDocument = { raw: document.with_nodes(current_nodes), }
  Ok(current.edit(edits).raw) catch {
    error => Err(InvalidEdit(error))
  }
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
  let edited = match
    edited_document(self.document, self.raw.authoring_nodes(), edits) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  match self.raw.queue_replacement(edited.nodes(), edited.names()) {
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
  let raw = document.raw
  @staging.StereoDspTopologyController::from_nodes(
    raw.nodes(),
    raw.names(),
    context,
    crossfade_samples~,
  ).map(controller => { raw: controller, document: raw, })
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
  let edited = match
    edited_document(self.document, self.raw.authoring_nodes(), edits) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  match self.raw.queue_replacement(edited.nodes(), edited.names()) {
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
