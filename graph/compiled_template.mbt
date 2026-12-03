///|
/// Topology artifact: template snapshot paired with its optimize_graph
/// result. Holds the minimum needed to answer post-optimization topology
/// questions ("is this node live?", "which envelopes survived?") without
/// allocating runtime buffers or per-voice state.
///
/// WHY a separate artifact from Dsp: Dsp conflates topology
/// with runtime state. Binding validation and pool-level envelope checks only
/// need topology — making that a lightweight standalone type avoids
/// paying for buffers we never use, and keeps the API mono/stereo-agnostic
/// (the same AnalyzedGraph shape applies to any graph variant).
///
/// `AnalyzedGraph::analyze(GraphDocument)` is the authoring/runtime
/// crossing; the implementation lives in `graph/internal/template`.
pub struct AnalyzedGraph {
  priv raw : @template.AnalyzedGraph
}

///|
fn AnalyzedGraph::raw(self : AnalyzedGraph) -> @template.AnalyzedGraph {
  self.raw
}

///|
/// Structural equality for analyzed template artifacts.
pub impl Eq for AnalyzedGraph with fn equal(self, other) {
  self.raw == other.raw
}

///|
pub extend AnalyzedGraph with Eq::{not_equal, equal}

///|
/// Snapshot `document` and run optimize_graph once. Infallible: the
/// document's names and references are already checked, and the optimizer
/// does not depend on the sample rate or block size.
pub fn AnalyzedGraph::analyze(document : GraphDocument) -> AnalyzedGraph {
  { raw: document.raw.analyze(), }
}

///|
/// The name of authoring position `position`.
fn AnalyzedGraph::name_at(self : AnalyzedGraph, position : Int32) -> String {
  self.raw.names()[position]
}

///|
/// The names of the ADSR nodes that survived optimize_graph, in authoring
/// order.
pub fn AnalyzedGraph::adsr_nodes(self : AnalyzedGraph) -> ReadOnlyArray[String] {
  let positions = self.raw.adsr_authoring_indices()
  ReadOnlyArray::makei(positions.length(), i => self.name_at(positions[i]))
}
