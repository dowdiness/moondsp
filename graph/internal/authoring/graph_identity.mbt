///|
/// Named authoring nodes: `nodes[i]` is named `names[i]`, and every input is
/// the position of another node. Names are valid ids and distinct; a name an
/// edit removed is retired and never names a new node.
pub struct GraphDocument {
  priv revision : @identity.Revision
  priv names : FixedArray[String]
  priv nodes : Array[DspNode]
  priv retired : Map[String, Bool]
}

///|
/// The caller has checked the names: valid ids, distinct.
pub fn GraphDocument::GraphDocument(
  names : FixedArray[String],
  nodes : Array[DspNode],
) -> GraphDocument {
  { revision: @identity.Revision::zero(), names, nodes, retired: {}, }
}

///|
pub fn is_node_name(name : String) -> Bool {
  try {
    ignore(@identity.GraphNodeId::from_string(name))
    true
  } catch {
    _ => false
  }
}

///|
pub fn GraphDocument::revision(self : GraphDocument) -> @identity.Revision {
  self.revision
}

///|
pub fn GraphDocument::length(self : GraphDocument) -> Int32 {
  self.nodes.length()
}

///|
pub fn GraphDocument::names(self : GraphDocument) -> FixedArray[String] {
  self.names
}

///|
pub fn GraphDocument::nodes(self : GraphDocument) -> Array[DspNode] {
  self.nodes.copy()
}

///|
/// The position of the node named `name`, or -1.
pub fn GraphDocument::position(self : GraphDocument, name : String) -> Int32 {
  @model.name_position(self.names, name)
}

///|
pub fn GraphDocument::contains_retired_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.retired.contains(name)
}

///|
pub fn GraphDocument::analyze(self : GraphDocument) -> @template.AnalyzedGraph {
  @template.AnalyzedGraph::analyze(self.nodes, self.names)
}

///|
/// This document as the next revision: one per accepted edit batch.
pub fn GraphDocument::next_revision(self : GraphDocument) -> GraphDocument {
  { ..self, revision: self.revision.next(), }
}

///|
/// The same document with nodes of its own, so `apply_control` writes no
/// other document.
pub fn GraphDocument::copy(self : GraphDocument) -> GraphDocument {
  { ..self, nodes: self.nodes.map(@model.clone_node), }
}

///|
/// Write the value `control` sets into its node, in place. The caller has
/// checked `control` against a graph compiled from this document.
pub fn GraphDocument::apply_control(
  self : GraphDocument,
  control : GraphControl,
) -> Unit {
  guard control.kind() is SetParam else { return }
  let node = self.nodes[self.position(control.node())]
  if @model.node_param(node, control.param()) is Some(cell) {
    cell.val = control.value()
  }
}

///|
/// The document with `node`, named `name`, appended. The caller has checked
/// `name` is a valid id, neither present nor retired; `node`'s inputs are
/// positions in the document this returns.
pub fn GraphDocument::insert(
  self : GraphDocument,
  name : String,
  node : DspNode,
) -> GraphDocument {
  let count = self.names.length()
  let nodes = self.nodes.copy()
  nodes.push(node)
  {
    ..self,
    names: FixedArray::makei(count + 1, i => {
      if i < count {
        self.names[i]
      } else {
        name
      }
    }),
    nodes,
  }
}

///|
/// The document with `node` at `position`; `node`'s inputs are positions in
/// this document.
pub fn GraphDocument::replace(
  self : GraphDocument,
  position : Int32,
  node : DspNode,
) -> GraphDocument {
  let nodes = self.nodes.copy()
  nodes[position] = node
  { ..self, nodes, }
}

///|
/// The document without the node at `position`, whose name is retired; every
/// input that read it reads its first input instead. `None` when it has no
/// first input other than itself and another node reads it.
pub fn GraphDocument::delete(
  self : GraphDocument,
  position : Int32,
) -> GraphDocument? {
  let count = self.nodes.length()
  let remap = FixedArray::makei(count, i => if i < position { i } else { i - 1 })
  let first_input = match self.nodes[position].inputs() {
    [input, ..] if input != position => Some(input)
    _ => None
  }
  if first_input is Some(input) {
    remap[position] = remap[input]
  }
  let names : Array[String] = Array(capacity=count - 1)
  let nodes : Array[DspNode] = Array(capacity=count - 1)
  for index, node in self.nodes {
    guard index != position else { continue }
    if first_input is None && node.inputs().contains(position) {
      return None
    }
    names.push(self.names[index])
    nodes.push(@model.map_node_inputs(node, input => remap[input]))
  }
  let retired = Map::from_iter(self.retired.iter())
  retired[self.names[position]] = true
  Some({ ..self, names: FixedArray::from_array(names), nodes, retired, })
}
