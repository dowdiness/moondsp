///|
/// Why a topology edit batch cannot be queued.
#derive(Debug)
pub(all) enum GraphTopologyQueueError {
  PendingSwap
  InvalidEdit(GraphDocumentError)
  /// A binding no longer validates against the edited document.
  InvalidBindings(ControlBindingError)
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
/// Why a topology controller cannot be made from a document.
#derive(Debug)
pub(all) suberror TopologyControllerError {
  /// A binding does not validate against the document.
  Bindings(ControlBindingError)
  /// The document's graph does not compile.
  Compile(GraphCompileError)
}

///|
pub extend TopologyControllerError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for TopologyControllerError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend TopologyControllerError with Show::{to_string, output}

///|
/// The template `document` makes with `bindings` validated against it, and
/// its compiled graph, or why there is none.
fn[K : Eq, G] controlled_graph(
  document : @authoring.GraphDocument,
  bindings : Array[ControlBinding[K]],
  compile : (BoundTemplate[K]) -> G raise GraphCompileError,
) -> G raise TopologyControllerError {
  let template = BoundTemplate::of({ raw: document.analyze(), }, bindings) catch {
    error => raise Bindings(error)
  }
  compile(template) catch {
    error => raise Compile(error)
  }
}

///|
/// The template `edits` make of `document` with `bindings` validated against
/// it, or why there is none.
fn[K : Eq] edited_template(
  document : @authoring.GraphDocument,
  edits : Array[GraphTopologyEdit],
  bindings : Array[ControlBinding[K]],
) -> Result[
  (@authoring.GraphDocument, BoundTemplate[K]),
  GraphTopologyQueueError,
] {
  let current : GraphDocument = { raw: document, }
  let edited = current.edit(edits).raw catch {
      error => return Err(InvalidEdit(error))
    }
  let template = BoundTemplate::of({ raw: edited.analyze(), }, bindings) catch {
    error => return Err(InvalidBindings(error))
  }
  Ok((edited, template))
}

///|
/// Write the values `slot` sets into the parameters of `document`, the
/// document the graph `slots` address was analyzed from.
fn[K] write_document(
  document : @authoring.GraphDocument,
  slots : SlotTable[K],
  slot : Int32,
  value : Double,
) -> Unit {
  guard slots.table.row(slot) is Some(targets) else { return }
  for index in 0..<targets.length() {
    if targets[index] is Graph(target, unit~, scale~) {
      document.set_param(
        target.raw.node,
        target.raw.param,
        unit.convert(value) * scale,
      )
    }
  }
}

///|
/// Write the values `batch` sets into the parameters of `document`.
fn[K] write_document_batch(
  document : @authoring.GraphDocument,
  slots : SlotTable[K],
  batch : ControlBatch[K],
) -> Unit {
  for index in 0..<batch.raw.length() {
    write_document(
      document,
      slots,
      batch.raw.slot(index),
      batch.raw.value(index),
    )
  }
}

///|
/// Mono graph whose topology edits recompile it and cross over through a
/// hot swap, continuing each surviving node's state. Its bindings are
/// validated again against each edited document, so its slots stay those of
/// its first template.
pub struct DspTopologyController[K] {
  priv swap : DspHotSwap[K]
  priv bindings : Array[ControlBinding[K]]
  /// The context the graph was compiled with, which a recompile reuses so it
  /// keeps the sample store (ADR-0026 Decision 2).
  priv context : DspContext
  /// The document the newest graph plays, with the values controls have set.
  priv mut document : @authoring.GraphDocument
}

///|
/// A controller playing `document` with `bindings`, or why there is none.
pub fn[K : Eq] DspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController[K] raise TopologyControllerError {
  let document = document.raw.copy()
  let graph = controlled_graph(document, bindings, template => {
    Dsp::compile(template, context)
  })
  {
    swap: DspHotSwap::from_graph(graph, crossfade_samples~),
    bindings: bindings.copy(),
    context,
    document,
  }
}

///|
/// The slot of `key`, or `None` when the bindings do not bind it.
pub fn[K : Eq] DspTopologyController::slot(
  self : DspTopologyController[K],
  key : K,
) -> ControlSlot? {
  self.swap.active.slots.slot(key)
}

///|
/// Queue one topology edit for the next block boundary.
pub fn[K : Eq] DspTopologyController::queue_topology_edit(
  self : DspTopologyController[K],
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch for the next block boundary. The
/// batch is transactional: an edit that cannot apply, a binding that no
/// longer validates, or a recompilation failure rejects the whole batch and
/// leaves the current graph unchanged.
pub fn[K : Eq] DspTopologyController::queue_topology_edits(
  self : DspTopologyController[K],
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  let (edited, template) = match
    edited_template(self.document, edits, self.bindings) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  self.swap.settle()
  guard self.swap.pending is None else { return Err(PendingSwap) }
  let next = Dsp::compile(template, self.context) catch {
    _ => return Err(RecompileRejected)
  }
  next.raw
  .raw_graph()
  .copy_compatible_runtime_state_from(self.swap.active.raw.raw_graph())
  match self.swap.queue_swap(next) {
    Ok(_) => {
      self.document = edited
      Ok(())
    }
    Err(error) => Err(HotSwap(error))
  }
}

///|
/// Process one block through the active or crossfading mono graph.
pub fn[K] DspTopologyController::process(
  self : DspTopologyController[K],
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.swap.process(context, output)
}

///|
/// Set every target of `slot` in the active and any pending graph, and in
/// the document later edits start from.
pub fn[K] DspTopologyController::write(
  self : DspTopologyController[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  let error = self.swap.write(slot, value)
  if error is None {
    write_document(self.document, self.swap.newest().slots, slot.index, value)
  }
  error
}

///|
/// Resolve `key` and `write` it.
pub fn[K : Eq] DspTopologyController::set(
  self : DspTopologyController[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  let index = self.swap.active.slots.index_of(key)
  guard index >= 0 else {
    return Some(self.swap.rejection.unbound_key(self.swap.active.slots, key))
  }
  self.write({ index, }, value)
}

///|
/// Check the whole batch against the active and any pending graph, then set
/// it in order in both and in the document.
pub fn[K] DspTopologyController::set_all(
  self : DspTopologyController[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  let error = self.swap.set_all(batch)
  if error is None {
    write_document_batch(self.document, self.swap.newest().slots, batch)
  }
  error
}

///|
/// What the last control this controller rejected was; see
/// `Dsp::last_rejection`.
pub fn[K] DspTopologyController::last_rejection(
  self : DspTopologyController[K],
) -> GraphRejection[K]? {
  self.swap.last_rejection()
}

///|
/// Terminal-stereo counterpart of `DspTopologyController`.
pub struct StereoDspTopologyController[K] {
  priv swap : StereoDspHotSwap[K]
  priv bindings : Array[ControlBinding[K]]
  priv context : DspContext
  priv mut document : @authoring.GraphDocument
}

///|
/// A controller playing `document` with `bindings`; see
/// `DspTopologyController::from_document`.
pub fn[K : Eq] StereoDspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController[K] raise TopologyControllerError {
  let document = document.raw.copy()
  let graph = controlled_graph(document, bindings, template => {
    StereoDsp::compile(template, context)
  })
  {
    swap: StereoDspHotSwap::from_graph(graph, crossfade_samples~),
    bindings: bindings.copy(),
    context,
    document,
  }
}

///|
/// The slot of `key`, or `None` when the bindings do not bind it.
pub fn[K : Eq] StereoDspTopologyController::slot(
  self : StereoDspTopologyController[K],
  key : K,
) -> ControlSlot? {
  self.swap.active.slots.slot(key)
}

///|
/// Queue one topology edit for the next block boundary.
pub fn[K : Eq] StereoDspTopologyController::queue_topology_edit(
  self : StereoDspTopologyController[K],
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError] {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch; see
/// `DspTopologyController::queue_topology_edits`.
pub fn[K : Eq] StereoDspTopologyController::queue_topology_edits(
  self : StereoDspTopologyController[K],
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError] {
  let (edited, template) = match
    edited_template(self.document, edits, self.bindings) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  self.swap.settle()
  guard self.swap.pending is None else { return Err(PendingSwap) }
  let next = StereoDsp::compile(template, self.context) catch {
    _ => return Err(RecompileRejected)
  }
  next.raw
  .raw_graph()
  .copy_compatible_runtime_state_from(self.swap.active.raw.raw_graph())
  match self.swap.queue_swap(next) {
    Ok(_) => {
      self.document = edited
      Ok(())
    }
    Err(error) => Err(HotSwap(error))
  }
}

///|
/// Process one block through the active or crossfading stereo graph.
pub fn[K] StereoDspTopologyController::process(
  self : StereoDspTopologyController[K],
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.swap.process(context, left_output, right_output)
}

///|
/// Set every target of `slot`; see `DspTopologyController::write`.
pub fn[K] StereoDspTopologyController::write(
  self : StereoDspTopologyController[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  let error = self.swap.write(slot, value)
  if error is None {
    write_document(self.document, self.swap.newest().slots, slot.index, value)
  }
  error
}

///|
/// Resolve `key` and `write` it.
pub fn[K : Eq] StereoDspTopologyController::set(
  self : StereoDspTopologyController[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  let index = self.swap.active.slots.index_of(key)
  guard index >= 0 else {
    return Some(self.swap.rejection.unbound_key(self.swap.active.slots, key))
  }
  self.write({ index, }, value)
}

///|
/// Set a control batch; see `DspTopologyController::set_all`.
pub fn[K] StereoDspTopologyController::set_all(
  self : StereoDspTopologyController[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  let error = self.swap.set_all(batch)
  if error is None {
    write_document_batch(self.document, self.swap.newest().slots, batch)
  }
  error
}

///|
/// The last control this controller rejected; see
/// `DspTopologyController::last_rejection`.
pub fn[K] StereoDspTopologyController::last_rejection(
  self : StereoDspTopologyController[K],
) -> GraphRejection[K]? {
  self.swap.last_rejection()
}
