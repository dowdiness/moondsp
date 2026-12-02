///|
#derive(Debug)
pub(all) suberror GraphDocumentError {
  InvalidNodeId(String)
  DuplicateNodeId(String)
  MissingNodeId(String)
  RetiredNodeId(String)
  /// Edit `Int32` of a batch cannot apply.
  Topology(Int32, GraphTopologyEditError)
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
/// `error` from edit `edit` of a batch, applied to a document named `names`.
fn graph_document_error_from_authoring(
  error : @authoring.GraphDocumentError,
  edit : Int32,
  names : FixedArray[String],
) -> GraphDocumentError {
  match error {
    InvalidNodeId(name) => InvalidNodeId(name)
    DuplicateNodeId(name) => DuplicateNodeId(name)
    MissingNodeId(name) => MissingNodeId(name)
    RetiredNodeId(name) => RetiredNodeId(name)
    Topology(error) =>
      Topology(edit, graph_topology_edit_error_from_staging(error, names))
  }
}

///|
/// Named graph nodes: the authoring exchange type. Every name is a valid id
/// and names one node; every input names a node of the document.
pub struct GraphDocument {
  priv raw : @authoring.GraphDocument
}

///|
/// The document of `entries`, in authoring order. Checks each name is a
/// valid id and new, then that every input names an entry. An input may name
/// a later entry (a feedback edge).
pub fn GraphDocument::of(
  entries : Array[(String, DspNode)],
) -> GraphDocument raise GraphDocumentError {
  let names = FixedArray::makei(entries.length(), i => entries[i].0)
  for index, name in names {
    @authoring.check_node_name(name) catch {
      _ => raise InvalidNodeId(name)
    }
    for earlier in 0..<index {
      guard names[earlier] != name else { raise DuplicateNodeId(name) }
    }
  }
  let nodes = entries.map(entry => {
    entry.1.resolve(names) catch {
      error => raise graph_document_error_from_authoring(error, 0, names)
    }
  })
  { raw: @authoring.GraphDocument(names, nodes), }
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
  self.raw.nodes().mapi((i, node) => (names[i], DspNode::named(node, names)))
}

///|
/// The node named `name`.
pub fn GraphDocument::node(self : GraphDocument, name : String) -> DspNode? {
  let position = self.raw.position(name)
  guard position >= 0 else { return None }
  Some(DspNode::named(self.raw.nodes()[position], self.raw.names()))
}

///|
pub fn GraphDocument::contains_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.raw.position(name) >= 0
}

///|
/// Did an edit remove a node named `name`? Such a name never names a new node.
pub fn GraphDocument::contains_retired_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.raw.contains_retired_node(name)
}

///|
/// The document after `edits`, applied in order, as the next revision; on
/// error, the error of the first edit that cannot apply.
pub fn GraphDocument::edit(
  self : GraphDocument,
  edits : Array[GraphTopologyEdit],
) -> GraphDocument raise GraphDocumentError {
  let mut raw = self.raw
  for index, edit in edits {
    let names = raw.names()
    raw = edit.apply_to(raw) catch {
      error => raise graph_document_error_from_authoring(error, index, names)
    }
  }
  { raw: raw.next_revision(), }
}
