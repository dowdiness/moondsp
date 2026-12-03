///|
/// Why a topology edit batch cannot be queued.
#derive(Debug)
pub(all) enum GraphTopologyQueueError[K] {
  PendingSwap
  InvalidEdit(GraphDocumentError)
  /// A binding no longer validates against the edited document.
  InvalidBindings(ControlBindingError[K])
  RecompileRejected
  HotSwap(HotSwapQueueError)
}

///|
pub extend GraphTopologyQueueError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl[K : Debug] Show for GraphTopologyQueueError[K] with fn output(
  self,
  logger,
) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphTopologyQueueError with Show::{to_string, output}

///|
/// The template `edits` make of `document` with `bindings` validated against
/// it, or why there is none.
fn[K : Eq] edited_template(
  document : @authoring.GraphDocument,
  edits : Array[GraphTopologyEdit],
  bindings : Array[ControlBinding[K]],
) -> Result[
  (@authoring.GraphDocument, BoundTemplate[K]),
  GraphTopologyQueueError[K],
] {
  let current : GraphDocument = { raw: document, }
  let edited = current.edit(edits).raw catch {
      error => return Err(InvalidEdit(error))
    }
  match BoundTemplate::of({ raw: edited.analyze(), }, bindings) {
    Ok(template) => Ok((edited, template))
    Err(error) => Err(InvalidBindings(error))
  }
}

///|
/// Write the values `key` sets into the parameters of `document`, the
/// document `template` was analyzed from.
fn[K : Eq] write_document(
  document : @authoring.GraphDocument,
  template : BoundTemplate[K],
  key : K,
  value : Double,
) -> Unit {
  guard template.bindings.bindings(key) is Some(targets) else { return }
  for target in targets {
    if target is Graph(target, unit~, scale~) {
      document.set_param(
        target.raw.node,
        target.raw.param,
        unit.convert(value) * scale,
      )
    }
  }
}

///|
/// Mono graph whose topology edits recompile it and cross over through a
/// hot swap, continuing each surviving node's state. Its bindings are
/// validated again against each edited document.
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
/// A controller playing `document` with `bindings`; `None` when the bindings
/// do not validate or the graph does not compile.
pub fn[K : Eq] DspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> DspTopologyController[K]? {
  let document = document.raw.copy()
  guard BoundTemplate::of({ raw: document.analyze(), }, bindings)
    is Ok(template) else {
    return None
  }
  Dsp::compile(template, context).map(graph => {
    swap: DspHotSwap::from_graph(graph, crossfade_samples~),
    bindings: bindings.copy(),
    context,
    document,
  })
}

///|
/// Queue one topology edit for the next block boundary.
pub fn[K : Eq] DspTopologyController::queue_topology_edit(
  self : DspTopologyController[K],
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError[K]] {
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
) -> Result[Unit, GraphTopologyQueueError[K]] {
  let (edited, template) = match
    edited_template(self.document, edits, self.bindings) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  self.swap.settle()
  guard self.swap.pending is None else { return Err(PendingSwap) }
  guard Dsp::compile(template, self.context) is Some(next) else {
    return Err(RecompileRejected)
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
/// Set every target of `key` in the active and any pending graph, and in the
/// document later edits start from.
pub fn[K : Eq] DspTopologyController::set(
  self : DspTopologyController[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  let result = self.swap.set(key, value)
  if result is Ok(_) {
    write_document(self.document, self.swap.newest().template, key, value)
  }
  result
}

///|
/// Check every control against the active and any pending graph, then set
/// them in order in both and in the document.
pub fn[K : Eq] DspTopologyController::set_all(
  self : DspTopologyController[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  let result = self.swap.set_all(controls)
  if result is Ok(_) {
    let template = self.swap.newest().template
    for control in controls {
      write_document(self.document, template, control.0, control.1)
    }
  }
  result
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
/// A controller playing `document` with `bindings`; `None` when the bindings
/// do not validate or the graph does not compile.
pub fn[K : Eq] StereoDspTopologyController::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
) -> StereoDspTopologyController[K]? {
  let document = document.raw.copy()
  guard BoundTemplate::of({ raw: document.analyze(), }, bindings)
    is Ok(template) else {
    return None
  }
  StereoDsp::compile(template, context).map(graph => {
    swap: StereoDspHotSwap::from_graph(graph, crossfade_samples~),
    bindings: bindings.copy(),
    context,
    document,
  })
}

///|
/// Queue one topology edit for the next block boundary.
pub fn[K : Eq] StereoDspTopologyController::queue_topology_edit(
  self : StereoDspTopologyController[K],
  edit : GraphTopologyEdit,
) -> Result[Unit, GraphTopologyQueueError[K]] {
  self.queue_topology_edits([edit])
}

///|
/// Queue an ordered topology-edit batch; see
/// `DspTopologyController::queue_topology_edits`.
pub fn[K : Eq] StereoDspTopologyController::queue_topology_edits(
  self : StereoDspTopologyController[K],
  edits : Array[GraphTopologyEdit],
) -> Result[Unit, GraphTopologyQueueError[K]] {
  let (edited, template) = match
    edited_template(self.document, edits, self.bindings) {
    Ok(edited) => edited
    Err(error) => return Err(error)
  }
  self.swap.settle()
  guard self.swap.pending is None else { return Err(PendingSwap) }
  guard StereoDsp::compile(template, self.context) is Some(next) else {
    return Err(RecompileRejected)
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
/// Set every target of `key`; see `DspTopologyController::set`.
pub fn[K : Eq] StereoDspTopologyController::set(
  self : StereoDspTopologyController[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  let result = self.swap.set(key, value)
  if result is Ok(_) {
    write_document(self.document, self.swap.newest().template, key, value)
  }
  result
}

///|
/// Set a control batch; see `DspTopologyController::set_all`.
pub fn[K : Eq] StereoDspTopologyController::set_all(
  self : StereoDspTopologyController[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  let result = self.swap.set_all(controls)
  if result is Ok(_) {
    let template = self.swap.newest().template
    for control in controls {
      write_document(self.document, template, control.0, control.1)
    }
  }
  result
}
