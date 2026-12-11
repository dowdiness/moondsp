///|
/// Shared test constants for root-package blackbox tests (integration, tagless, etc.).
/// Graph-specific constants live in graph/graph_test_helpers_test.mbt.
const HALF_GAIN : Double = 0.5

///|
/// A control key in root-package graph tests: a node's parameter, or an
/// envelope's gate.
#derive(Eq, Debug)
enum TestKey {
  Param(String, @moondsp.NodeParam)
  Gate(String)
}

///|
/// Each key bound to the target it names.
fn bindings_of(keys : Array[TestKey]) -> Array[@moondsp.Binding[TestKey]] {
  keys.map(key => {
    match key {
      Param(node, param) => @moondsp.Binding::param(key~, node~, param~)
      Gate(node) => @moondsp.Binding::gate(key~, node~)
    }
  })
}

///|
/// `graph` with each key bound to the target it names.
fn keyed(
  graph : @moondsp.Patch[Unit],
  keys : Array[TestKey],
) -> @moondsp.Patch[TestKey] raise @moondsp.PatchError {
  graph.with_controls(bindings_of(keys))
}

///|
/// `controls` staged for the slots `slot` resolves; aborts on a key it does
/// not resolve.
fn[K] staged(
  slot : (K) -> @moondsp.ParamHandle[K]?,
  gate_slot : (K) -> @moondsp.GateHandle[K]?,
  controls : Array[(K, Double)],
) -> @moondsp.ControlUpdate[K] {
  let batch = @moondsp.ControlUpdate(capacity=controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    match slot(control.0) {
      Some(handle) => ignore(batch.set(handle, control.1))
      None =>
        ignore(batch.set_gate(gate_slot(control.0).unwrap(), control.1 == 1.0))
    }
  }
  batch
}
