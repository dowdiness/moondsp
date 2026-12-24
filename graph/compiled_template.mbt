///|
/// Topology artifact: template snapshot paired with its optimize_graph
/// result. Holds the minimum needed to answer post-optimization topology
/// questions ("is this node live?", "which envelopes survived?") without
/// allocating runtime buffers or per-voice state.
priv struct AnalyzedGraph {
  raw : @template.AnalyzedGraph
}

///|
fn AnalyzedGraph::raw(self : AnalyzedGraph) -> @template.AnalyzedGraph {
  self.raw
}

///|
/// Structural equality for analyzed template artifacts.
impl Eq for AnalyzedGraph with fn equal(self, other) {
  self.raw == other.raw
}

///|
/// The authoring node indices of the envelope nodes that survived optimize_graph.
fn AnalyzedGraph::envelope_nodes(self : AnalyzedGraph) -> ReadOnlyArray[Int32] {
  let positions = self.raw.envelope_positions()
  ReadOnlyArray::makei(positions.length(), i => {
    self.raw.authoring_index(positions[i])
  })
}
