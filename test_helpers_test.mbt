///|
/// Shared test constants for root-package blackbox tests (integration, tagless, etc.).
/// Graph-specific constants live in graph/graph_test_helpers_test.mbt.
const HALF_GAIN : Double = 0.5

///|
/// A control key in root-package graph tests: a node's parameter, or an
/// envelope's gate.
#derive(Eq, Debug)
enum TestKey {
  Param(String, @moondsp.GraphParam)
  Gate(String)
}

///|
/// Each key bound to the target it names.
fn bindings_of(
  keys : Array[TestKey],
) -> Array[@moondsp.ControlBinding[TestKey]] {
  keys.map(key => {
    match key {
      Param(node, param) => @moondsp.ControlBinding::graph(key~, node~, param~)
      Gate(node) => @moondsp.ControlBinding::gate(key~, node~)
    }
  })
}

///|
/// `graph` with each key bound to the target it names.
fn keyed(
  graph : @moondsp.AnalyzedGraph,
  keys : Array[TestKey],
) -> @moondsp.BoundTemplate[TestKey] raise @moondsp.ControlBindingError {
  @moondsp.BoundTemplate::of(graph, bindings_of(keys))
}

///|
/// `controls` staged for the slots `slot` resolves; aborts on a key it does
/// not resolve.
fn[K] staged(
  slot : (K) -> @moondsp.ControlSlot?,
  controls : Array[(K, Double)],
) -> @moondsp.ControlUpdate[K] {
  let batch = @moondsp.ControlUpdate(controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    batch.set(slot(control.0).unwrap(), control.1)
  }
  batch
}
