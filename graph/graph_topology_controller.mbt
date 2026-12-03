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
/// The value each slot last set since the document was last edited, and
/// the order the slots were last set in. Its arrays are sized by the slot
/// count when it is made; recording allocates nothing.
priv struct WrittenControls {
  values : FixedArray[Double]
  written : FixedArray[Bool]
  /// The written slots, the least recently set first.
  order : FixedArray[Int32]
  mut count : Int32
}

///|
fn WrittenControls::WrittenControls(slot_count : Int32) -> WrittenControls {
  {
    values: FixedArray::make(slot_count, 0.0),
    written: FixedArray::make(slot_count, false),
    order: FixedArray::make(slot_count, 0),
    count: 0,
  }
}

///|
/// Record that `slot` set `value`. Allocates nothing.
fn WrittenControls::record(
  self : WrittenControls,
  slot : Int32,
  value : Double,
) -> Unit {
  if self.written[slot] {
    let mut at = 0
    while self.order[at] != slot {
      at += 1
    }
    for index in at..<(self.count - 1) {
      self.order[index] = self.order[index + 1]
    }
    self.order[self.count - 1] = slot
  } else {
    self.written[slot] = true
    self.order[self.count] = slot
    self.count += 1
  }
  self.values[slot] = value
}

///|
/// Record each write of `batch`, in order. Allocates nothing.
fn[K] WrittenControls::record_batch(
  self : WrittenControls,
  batch : ControlBatch[K],
) -> Unit {
  for index in 0..<batch.raw.length() {
    self.record(batch.raw.slot(index), batch.raw.value(index))
  }
}

///|
/// `document` with the recorded values set on the parameters `slots`
/// targets, `slots` addressing a graph compiled from `document`.
fn[K] WrittenControls::fold(
  self : WrittenControls,
  document : @authoring.GraphDocument,
  slots : SlotTable[K],
) -> @authoring.GraphDocument {
  guard self.count > 0 else { return document }
  let params : Array[(Int32, @model.GraphParam, Double)] = []
  for index in 0..<self.count {
    let slot = self.order[index]
    guard slots.row(slot) is Some(targets) else { continue }
    for target in 0..<targets.length() {
      if targets[target] is Graph(target, unit~, scale~) {
        params.push(
          (
            target.raw.node,
            target.raw.param,
            unit.convert(self.values[slot]) * scale,
          ),
        )
      }
    }
  }
  document.with_params(params)
}

///|
fn WrittenControls::clear(self : WrittenControls) -> Unit {
  for index in 0..<self.count {
    self.written[self.order[index]] = false
  }
  self.count = 0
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
  /// The document the newest graph was compiled from.
  priv mut document : @authoring.GraphDocument
  /// What controls have set since `document`, which the next edit starts
  /// from.
  priv written : WrittenControls
}

///|
/// A controller playing `document` with `bindings`, or why there is none.
pub fn[K : Eq] DspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController[K] raise TopologyControllerError {
  let document = document.raw
  let graph = controlled_graph(document, bindings, template => {
    Dsp::compile(template, context)
  })
  {
    written: WrittenControls(graph.slots.keys.length()),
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
  let current = self.written.fold(self.document, self.swap.newest().slots)
  let (edited, template) = match
    edited_template(current, edits, self.bindings) {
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
      self.written.clear()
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
/// Set every target of `slot` in the active and any pending graph, and
/// record it for the document later edits start from. Allocates nothing.
pub fn[K] DspTopologyController::write(
  self : DspTopologyController[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  let error = self.swap.write(slot, value)
  if error is None {
    self.written.record(slot.index, value)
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
/// it in order in both and record it. Allocates nothing.
pub fn[K] DspTopologyController::set_all(
  self : DspTopologyController[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  let error = self.swap.set_all(batch)
  if error is None {
    self.written.record_batch(batch)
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
  priv written : WrittenControls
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
  let document = document.raw
  let graph = controlled_graph(document, bindings, template => {
    StereoDsp::compile(template, context)
  })
  {
    written: WrittenControls(graph.slots.keys.length()),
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
  let current = self.written.fold(self.document, self.swap.newest().slots)
  let (edited, template) = match
    edited_template(current, edits, self.bindings) {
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
      self.written.clear()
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
    self.written.record(slot.index, value)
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
    self.written.record_batch(batch)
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
