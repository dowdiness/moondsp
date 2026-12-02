///|
#derive(Debug)
pub(all) suberror GraphDocumentError {
  InvalidNodeId(String)
  DuplicateNodeId(String)
  MissingNodeId(String)
  RetiredNodeId(String)
  /// An edit the staging layer rejects, with positions of the document the
  /// edit applied to.
  Topology(GraphTopologyEditError)
}

///|
pub extend GraphDocumentError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphDocumentError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphDocumentError with Show::{to_string, output}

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
/// `name` is a valid id, or the error saying why not.
pub fn check_node_name(name : String) -> Unit raise GraphDocumentError {
  ignore(@identity.GraphNodeId::from_string(name)) catch {
    _ => raise InvalidNodeId(name)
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
/// The same names with `nodes` in their places; `nodes` has one node per name.
pub fn GraphDocument::with_nodes(
  self : GraphDocument,
  nodes : Array[DspNode],
) -> GraphDocument {
  { ..self, nodes: nodes.copy(), }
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
/// The position of the node named `name`.
pub fn GraphDocument::require(
  self : GraphDocument,
  name : String,
) -> Int32 raise GraphDocumentError {
  let position = self.position(name)
  guard position >= 0 else { raise MissingNodeId(name) }
  position
}

///|
fn GraphDocument::check_fresh(
  self : GraphDocument,
  names : Array[String],
) -> Unit raise GraphDocumentError {
  for index, name in names {
    check_node_name(name)
    for earlier in 0..<index {
      guard names[earlier] != name else { raise DuplicateNodeId(name) }
    }
    guard self.position(name) < 0 else { raise DuplicateNodeId(name) }
    guard !self.retired.contains(name) else { raise RetiredNodeId(name) }
  }
}

///|
/// Apply `edit`; `inserted` names the nodes it appends, in order.
fn GraphDocument::apply(
  self : GraphDocument,
  edit : GraphTopologyEdit,
  inserted : Array[String],
) -> GraphDocument raise GraphDocumentError {
  self.check_fresh(inserted)
  let result = match @staging.apply_topology_edit_result(self.nodes, edit) {
    Ok(result) => result
    Err(error) => raise Topology(error)
  }
  let old_to_new = result.old_to_new()
  let retired = Map::from_iter(self.retired.iter())
  let names : Array[String] = []
  for index in 0..<self.names.length() {
    if old_to_new[index] >= 0 {
      names.push(self.names[index])
    } else {
      retired[self.names[index]] = true
    }
  }
  names.append(inserted)
  {
    revision: self.revision,
    names: FixedArray::from_array(names),
    nodes: result.nodes(),
    retired,
  }
}

///|
/// `replacement`'s inputs are positions in this document.
pub fn GraphDocument::replace_node(
  self : GraphDocument,
  name : String,
  replacement : DspNode,
) -> GraphDocument raise GraphDocumentError {
  self.apply(GraphTopologyEdit::replace_node(self.require(name), replacement), [])
}

///|
pub fn GraphDocument::rewire_input(
  self : GraphDocument,
  name : String,
  slot : GraphTopologyInputSlot,
  source : String,
) -> GraphDocument raise GraphDocumentError {
  self.apply(
    GraphTopologyEdit::rewire_input(
      self.require(name),
      slot,
      self.require(source),
    ),
    [],
  )
}

///|
pub fn GraphDocument::insert_node(
  self : GraphDocument,
  inserted : String,
  node : DspNode,
  retarget : String,
  slot : GraphTopologyInputSlot,
) -> GraphDocument raise GraphDocumentError {
  self.apply(
    GraphTopologyEdit::insert_node(self.require(retarget), slot, node),
    [inserted],
  )
}

///|
/// `chain` gives each inserted node with its name, in chain order.
pub fn GraphDocument::insert_chain(
  self : GraphDocument,
  chain : Array[(String, DspNode)],
  retarget : String,
  slot : GraphTopologyInputSlot,
) -> GraphDocument raise GraphDocumentError {
  self.apply(
    GraphTopologyEdit::insert_chain(
      self.require(retarget),
      slot,
      chain.map(entry => entry.1),
    ),
    chain.map(entry => entry.0),
  )
}

///|
pub fn GraphDocument::delete_node(
  self : GraphDocument,
  name : String,
  retarget : String,
  slot : GraphTopologyInputSlot,
  replacement : String,
) -> GraphDocument raise GraphDocumentError {
  self.apply(
    GraphTopologyEdit::delete_node(
      self.require(name),
      self.require(retarget),
      slot,
      self.require(replacement),
    ),
    [],
  )
}

///|
pub fn GraphDocument::delete_chain(
  self : GraphDocument,
  start : String,
  end : String,
  retarget : String,
  slot : GraphTopologyInputSlot,
  replacement : String,
) -> GraphDocument raise GraphDocumentError {
  self.apply(
    GraphTopologyEdit::delete_chain(
      self.require(start),
      self.require(end),
      self.require(retarget),
      slot,
      self.require(replacement),
    ),
    [],
  )
}
