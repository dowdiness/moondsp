///|
#derive(Debug)
pub(all) suberror GraphDocumentError {
  InvalidNodeId(String)
  DuplicateNodeId(String)
  MissingNodeId(String)
  /// Edit `Int32` of a batch cannot apply.
  Topology(Int32, GraphTopologyEditError)
  /// The node's parameter value lies outside its domain at every sample rate.
  InvalidParamValue(String, GraphParam, Double)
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
/// Named graph nodes: the authoring exchange type. Every name is a valid id
/// and names one node; every input names a node of the document.
pub struct GraphDocument {
  priv raw : @authoring.GraphDocument
}

///|
/// The document of `entries`, in authoring order. Checks each name is a
/// valid id and new, then that each node's parameters lie in their domains
/// and every input names an entry. An input may name a later entry (a
/// feedback edge).
pub fn GraphDocument::of(
  entries : Array[(String, DspNode)],
) -> GraphDocument raise GraphDocumentError {
  let names = FixedArray::makei(entries.length(), i => entries[i].0)
  for index, name in names {
    guard @authoring.is_node_name(name) else { raise InvalidNodeId(name) }
    for earlier in 0..<index {
      guard names[earlier] != name else { raise DuplicateNodeId(name) }
    }
  }
  let nodes = entries.map(entry => {
    entry.1.check_params(entry.0)
    match by_position(entry.1, input => @model.name_position(names, input)) {
      Ok(node) => node
      Err(input) => raise MissingNodeId(input)
    }
  })
  { raw: @authoring.GraphDocument(names, nodes), }
}

///|
/// `node` reading input `position(name)` for each input name, or the first
/// input name whose position is -1.
fn by_position(
  node : DspNode,
  position : (String) -> Int32,
) -> Result[@model.DspNode[Int32], String] {
  let mut missing = None
  let positioned = @model.map_node_inputs(node.node, input => {
    let at = position(input)
    if at < 0 && missing is None {
      missing = Some(input)
    }
    at
  })
  match missing {
    Some(input) => Err(input)
    None => Ok(positioned)
  }
}

///|
/// `raw` reading, for each input position, the node `names` names there.
fn by_name(raw : @model.DspNode[Int32], names : FixedArray[String]) -> DspNode {
  { node: @model.map_node_inputs(raw, input => names[input]), }
}

///|
pub fn GraphDocument::revision(self : GraphDocument) -> @identity.Revision {
  self.raw.revision()
}

///|
pub fn GraphDocument::length(self : GraphDocument) -> Int32 {
  self.raw.length()
}

///|
/// Each node with its name, in authoring order.
pub fn GraphDocument::entries(self : GraphDocument) -> Array[(String, DspNode)] {
  let names = self.raw.names()
  self.raw.nodes().mapi((i, node) => (names[i], by_name(node, names)))
}

///|
/// The node named `name`.
pub fn GraphDocument::node(self : GraphDocument, name : String) -> DspNode? {
  let position = self.raw.position(name)
  guard position >= 0 else { return None }
  Some(by_name(self.raw.nodes()[position], self.raw.names()))
}

///|
pub fn GraphDocument::contains_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.raw.position(name) >= 0
}

///|
/// Did an edit remove a node named `name`?
pub fn GraphDocument::contains_retired_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.raw.contains_retired_node(name)
}

///|
/// The document after `edits`, applied in order, as the next revision.
pub fn GraphDocument::edit(
  self : GraphDocument,
  edits : Array[GraphTopologyEdit],
) -> GraphDocument raise GraphDocumentError {
  let mut raw = self.raw
  for index, edit in edits {
    raw = edit.apply_to(raw, index)
  }
  { raw: raw.next_revision(), }
}
