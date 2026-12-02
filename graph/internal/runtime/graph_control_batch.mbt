///|
pub(all) enum GraphControlTarget {
  Param(Int32, GraphParamSlot)
  Gate(Int32)
}

///|
// Only the bound numeric update path can produce these failures.
// Keep a flat payload so rejected updates need no nested error allocation.
pub enum GraphControlBatchError {
  BatchCapacityExceeded
  InvalidBindingIndex(Int32)
  InvalidGateValue(Int32, Double)
  InvalidParamValue(Int32, DspNodeKind, GraphParamSlot, Double)
}

///|
priv enum ResolvedControlTarget {
  Param(Int32, Int32, GraphParamSlot, @model.ParamDomain)
  Gate(Int32, Adsr)
}

///|
pub struct GraphControlBatch {
  priv ids : FixedArray[Int32]
  priv values : FixedArray[Double]
  priv mut count : Int32
  priv mut overflowed : Bool
}

///|
pub fn GraphControlBatch::GraphControlBatch(
  capacity : Int32,
) -> GraphControlBatch {
  // Zero is an empty batch: an empty update succeeds, any push poisons it.
  guard capacity >= 0 else { abort("negative control batch capacity") }
  {
    ids: FixedArray::make(capacity, 0),
    values: FixedArray::make(capacity, 0.0),
    count: 0,
    overflowed: false,
  }
}

///|
pub fn GraphControlBatch::clear(self : GraphControlBatch) -> Unit {
  self.count = 0
  self.overflowed = false
}

///|
pub fn GraphControlBatch::length(self : GraphControlBatch) -> Int32 {
  self.count
}

///|
pub fn GraphControlBatch::push(
  self : GraphControlBatch,
  target : Int32,
  value : Double,
) -> Bool {
  guard self.count < self.ids.length() else {
    self.overflowed = true
    return false
  }
  self.ids[self.count] = target
  self.values[self.count] = value
  self.count += 1
  true
}

///|
fn Dsp::resolve_targets(
  self : Dsp,
  targets : Array[GraphControlTarget],
) -> Result[FixedArray[ResolvedControlTarget], GraphControlError] {
  let graph = self.0
  let bindings = []
  for target in targets {
    let authoring = match target {
      Param(i, _) | Gate(i) => i
    }
    guard authoring >= 0 && authoring < graph.index_map.length() else {
      return Err(InvalidNodeIndex(authoring))
    }
    let index = graph.index_map[authoring]
    guard index >= 0 else { return Err(OrphanNode(authoring)) }
    let node = graph.template[index]
    match target {
      Param(_, slot) => {
        guard @model.param_domain(node, slot) is Some(domain) else {
          return Err(InvalidSlotForNode(authoring, node.kind(), slot))
        }
        bindings.push(
          ResolvedControlTarget::Param(authoring, index, slot, domain),
        )
      }
      Gate(_) => {
        guard graph.nodes[index] is Adsr(env~, ..) else {
          return Err(InvalidGateNode(authoring, node.kind()))
        }
        bindings.push(ResolvedControlTarget::Gate(authoring, env))
      }
    }
  }
  Ok(FixedArray::makei(bindings.length(), i => bindings[i]))
}

///|
// Internal adapter runtime: bindings are constructed once, never replaced.
pub struct BoundDsp {
  priv graph : Dsp
  priv bindings : FixedArray[ResolvedControlTarget]
}

///|
pub suberror BoundGraphError {
  InvalidGraph(GraphCompileError)
  ControlRejected(GraphControlError)
}

///|
pub fn BoundDsp::BoundDsp(
  template : AnalyzedGraph,
  context : DspContext,
  targets : Array[GraphControlTarget],
) -> BoundDsp raise BoundGraphError {
  let graph = match Dsp::compile_result(template, context) {
    Ok(graph) => graph
    Err(error) => raise InvalidGraph(error)
  }
  let bindings = match graph.resolve_targets(targets) {
    Ok(bindings) => bindings
    Err(error) => raise ControlRejected(error)
  }
  { graph, bindings, }
}

///|
pub fn BoundDsp::process(
  self : BoundDsp,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.graph.process(context, output)
}

///|
pub fn BoundDsp::update(
  self : BoundDsp,
  batch : GraphControlBatch,
) -> GraphControlBatchError? {
  guard !batch.overflowed else { return Some(BatchCapacityExceeded) }
  let graph = self.graph.0
  for i = 0; i < batch.count; i = i + 1 {
    let id = batch.ids[i]
    guard id >= 0 && id < self.bindings.length() else {
      return Some(InvalidBindingIndex(id))
    }
    let value = batch.values[i]
    match self.bindings[id] {
      Param(authoring, index, slot, domain) => {
        guard domain.contains(value, graph.compile_sample_rate) else {
          return Some(
            InvalidParamValue(
              authoring,
              graph.template[index].kind(),
              slot,
              value,
            ),
          )
        }
      }
      Gate(authoring, _) => {
        guard value == 0.0 || value == 1.0 else {
          return Some(InvalidGateValue(authoring, value))
        }
      }
    }
  }
  for i = 0; i < batch.count; i = i + 1 {
    if self.bindings[batch.ids[i]] is Param(_, index, slot, _) {
      graph.nodes[index].set(slot, batch.values[i])
    }
  }
  for i = 0; i < batch.count; i = i + 1 {
    if self.bindings[batch.ids[i]] is Gate(_, env) {
      if batch.values[i] == 1.0 {
        env.gate_on()
      } else {
        env.gate_off()
      }
    }
  }
  None
}
