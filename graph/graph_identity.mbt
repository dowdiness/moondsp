///|
#derive(Debug, Eq)
pub(all) suberror GraphDocumentError {
  InvalidNodeId(String)
  DuplicateNodeId(String)
  /// The node named first reads an input, named second, that names no entry.
  UnknownInput(String, String)
  /// Edit `Int32` of a batch cannot apply.
  Topology(Int32, GraphTopologyEditError)
  /// The node's parameter value lies outside its domain at every sample rate.
  InvalidParamValue(String, GraphParam, Double)
}

///|
pub extend GraphDocumentError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphDocumentError with Eq::{not_equal, equal}

///|
pub impl Show for GraphDocumentError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphDocumentError with Show::{to_string, output}

///|
/// Named graph nodes: the authoring exchange type. Every name is a valid id
/// and names one node; every input names a node of the document. A name an
/// edit removed is retired and never names a new node.
pub struct GraphDocument {
  priv revision : @identity.Revision
  /// Each node by its name, in authoring order.
  priv entries : Map[String, @model.DspNode[String]]
  priv retired : Map[String, Bool]
}

///|
fn is_node_name(name : String) -> Bool {
  try {
    ignore(@identity.GraphNodeId::from_string(name))
    true
  } catch {
    _ => false
  }
}

///|
/// The first input of `node` that names no entry of `entries`.
fn unknown_input(
  node : @model.DspNode[String],
  entries : Map[String, @model.DspNode[String]],
) -> String? {
  node.inputs().iter().find_first(input => !entries.contains(input))
}

///|
/// The document of `entries`, in authoring order. Checks each name is a
/// valid id and new, then that each node's parameters lie in their domains
/// and every input names an entry. An input may name a later entry (a
/// feedback edge).
pub fn GraphDocument::of(
  entries : Array[(String, DspNode)],
) -> GraphDocument raise GraphDocumentError {
  let named : Map[String, @model.DspNode[String]] = Map(
    [],
    capacity=entries.length(),
  )
  for entry in entries {
    let (name, node) = entry
    guard is_node_name(name) else { raise InvalidNodeId(name) }
    guard !named.contains(name) else { raise DuplicateNodeId(name) }
    named[name] = node.node
  }
  for entry in entries {
    let (name, node) = entry
    node.check_params(name)
    if unknown_input(node.node, named) is Some(input) {
      raise UnknownInput(name, input)
    }
  }
  { revision: @identity.Revision::zero(), entries: named, retired: {}, }
}

///|
pub fn GraphDocument::revision(self : GraphDocument) -> @identity.Revision {
  self.revision
}

///|
pub fn GraphDocument::length(self : GraphDocument) -> Int32 {
  self.entries.length()
}

///|
/// Each node with its name, in authoring order.
pub fn GraphDocument::entries(self : GraphDocument) -> Array[(String, DspNode)] {
  self.entries
  .iter()
  .map(entry => (entry.0, DspNode::{ node: entry.1, }))
  .to_array()
}

///|
/// The node named `name`.
pub fn GraphDocument::node(self : GraphDocument, name : String) -> DspNode? {
  self.entries.get(name).map(node => { node, })
}

///|
pub fn GraphDocument::contains_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.entries.contains(name)
}

///|
/// Did an edit remove a node named `name`?
pub fn GraphDocument::contains_retired_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.retired.contains(name)
}

///|
/// The document after `edits`, applied in order, as the next revision.
pub fn GraphDocument::edit(
  self : GraphDocument,
  edits : Array[GraphTopologyEdit],
) -> GraphDocument raise GraphDocumentError {
  self.apply([], edits)
}

///|
/// The document with each `(name, param, value)` of `params` set in order,
/// a later one over an earlier, then `edits` applied in order, as the next
/// revision. Every name of `params` names an entry and every value lies in
/// its parameter's domain.
fn GraphDocument::apply(
  self : GraphDocument,
  params : Array[(String, GraphParam, Double)],
  edits : Array[GraphTopologyEdit],
) -> GraphDocument raise GraphDocumentError {
  let entries = self.entries.copy()
  let retired = self.retired.copy()
  for entry in params {
    let (name, param, value) = entry
    entries[name] = @model.with_param(entries.at(name), param, value)
  }
  for index, edit in edits {
    edit.apply_to(entries, retired, index)
  }
  { revision: self.revision.next(), entries, retired, }
}
