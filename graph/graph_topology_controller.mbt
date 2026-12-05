///|
/// Why a topology edit batch cannot be queued.
#derive(Debug)
pub(all) suberror GraphTopologyQueueError {
  PendingSwap
  InvalidEdit(GraphDocumentError)
  /// A binding no longer validates against the edited document.
  InvalidBindings(ControlBindingError)
  /// The edited document's graph does not compile.
  RecompileRejected(GraphCompileError)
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
  /// The hot swap it plays through cannot be made.
  HotSwap(HotSwapError)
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
/// The template `document` makes with `params` set and `edits` applied,
/// with `bindings` validated against it.
fn[K : Eq] edited_template(
  document : GraphDocument,
  params : Array[(String, GraphParam, Double)],
  edits : Array[GraphTopologyEdit],
  bindings : Array[ControlBinding[K]],
) -> (GraphDocument, BoundTemplate[K]) raise GraphTopologyQueueError {
  let edited = document.apply(params, edits) catch {
    error => raise InvalidEdit(error)
  }
  let template = BoundTemplate::of(AnalyzedGraph::analyze(edited), bindings) catch {
    error => raise InvalidBindings(error)
  }
  (edited, template)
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
/// Each recorded value as a `(name, param, value)` of the parameters
/// `slots` targets, the least recently set first.
fn[K] WrittenControls::fold(
  self : WrittenControls,
  slots : SlotTable[K],
) -> Array[(String, GraphParam, Double)] {
  let params : Array[(String, GraphParam, Double)] = []
  for index in 0..<self.count {
    let slot = self.order[index]
    guard slots.row(slot) is Some(targets) else { continue }
    for target in 0..<targets.length() {
      if targets[target] is Graph(target, unit~, scale~) {
        params.push(
          (
            target.raw.name,
            target.raw.param,
            unit.convert(self.values[slot]) * scale,
          ),
        )
      }
    }
  }
  params
}

///|
fn WrittenControls::clear(self : WrittenControls) -> Unit {
  for index in 0..<self.count {
    self.written[self.order[index]] = false
  }
  self.count = 0
}

///|
/// Graph whose topology edits recompile it with its channel count and cross
/// over through a hot swap, continuing each surviving node's state. Its
/// bindings are validated again against each edited document, so its slots
/// stay those of its first template.
pub struct DspTopologyController[K] {
  priv swap : DspHotSwap[K]
  priv bindings : Array[ControlBinding[K]]
  /// The context the graph was compiled with, which a recompile reuses so it
  /// keeps the sample store (ADR-0026 Decision 2).
  priv context : DspContext
  /// The document the newest graph was compiled from.
  priv mut document : GraphDocument
  /// What controls have set since `document`, which the next edit starts
  /// from.
  priv written : WrittenControls
}

///|
/// A controller playing `document` with `bindings`, or why there is none.
/// Given `channels`, a document whose output has another channel count is
/// rejected; omitted, the output's channel count is inferred. A negative
/// `crossfade_samples` is rejected.
pub fn[K : Eq] DspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
  channels? : Channels,
) -> DspTopologyController[K] raise TopologyControllerError {
  let template = BoundTemplate::of(AnalyzedGraph::analyze(document), bindings) catch {
    error => raise Bindings(error)
  }
  let graph = Dsp::compile(template, context, channels?) catch {
    error => raise Compile(error)
  }
  {
    written: WrittenControls(graph.slots.keys.length()),
    swap: DspHotSwap::from_graph(graph, crossfade_samples~) catch {
      error => raise HotSwap(error)
    },
    bindings: bindings.copy(),
    context,
    document,
  }
}

///|
/// The channel count of every graph it plays.
pub fn[K] DspTopologyController::channels(
  self : DspTopologyController[K],
) -> Channels {
  self.swap.channels()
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
) -> Unit raise GraphTopologyQueueError {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch for the next block boundary. The
/// batch is transactional: an edit that cannot apply, a binding that no
/// longer validates, or a recompilation failure raises and leaves the
/// current graph unchanged.
pub fn[K : Eq] DspTopologyController::queue_topology_edits(
  self : DspTopologyController[K],
  edits : Array[GraphTopologyEdit],
) -> Unit raise GraphTopologyQueueError {
  let params = self.written.fold(self.swap.newest().slots)
  let (edited, template) = edited_template(
    self.document,
    params,
    edits,
    self.bindings,
  )
  self.swap.settle()
  guard self.swap.pending is None else { raise PendingSwap }
  let next = Dsp::compile(template, self.context, channels=self.channels()) catch {
    error => raise RecompileRejected(error)
  }
  next.raw.copy_compatible_runtime_state_from(self.swap.active.raw)
  self.swap.queue_swap(next) catch {
    error => raise HotSwap(error)
  }
  self.document = edited
  self.written.clear()
}

///|
/// Process one block of the context's block size into the buffers `left`
/// and `right` give, through the active or crossfading graph. Allocates
/// nothing.
pub fn[K] DspTopologyController::process(
  self : DspTopologyController[K],
  context : DspContext,
) -> Unit {
  self.swap.process(context)
}

///|
/// The output's channel 0 as the last `process` rendered it: the same
/// buffer across edits. Read it after each `process`; the next one
/// overwrites it.
pub fn[K] DspTopologyController::left(
  self : DspTopologyController[K],
) -> BufferView {
  self.swap.left()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] DspTopologyController::right(
  self : DspTopologyController[K],
) -> BufferView {
  self.swap.right()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call; see `DspHotSwap::last_sanitized_count`.
pub fn[K] DspTopologyController::last_sanitized_count(
  self : DspTopologyController[K],
) -> Int32 {
  self.swap.last_sanitized_count()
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
