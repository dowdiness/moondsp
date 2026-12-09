///|
/// Named graph nodes: the authoring exchange type. Every name is a valid id
/// and names one node; every input names a node of the document. A name an
/// edit removed is retired and never names a new node.
priv struct GraphDocument {
  revision : @identity.Revision
  /// Each node by its name, in authoring order.
  entries : Map[String, @model.DspNode[String]]
  retired : Map[String, Bool]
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
fn GraphDocument::of(
  entries : Array[(String, Node)],
) -> GraphDocument raise PatchError {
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
fn GraphDocument::revision(self : GraphDocument) -> @identity.Revision {
  self.revision
}

///|
fn GraphDocument::length(self : GraphDocument) -> Int32 {
  self.entries.length()
}

///|
/// Each node with its name, in authoring order.
fn GraphDocument::entries(self : GraphDocument) -> Array[(String, Node)] {
  self.entries
  .iter()
  .map(entry => (entry.0, Node::{ node: entry.1, }))
  .to_array()
}

///|
/// The node named `name`.
fn GraphDocument::node(self : GraphDocument, name : String) -> Node? {
  self.entries.get(name).map(node => { node, })
}

///|
fn GraphDocument::contains_node(self : GraphDocument, name : String) -> Bool {
  self.entries.contains(name)
}

///|
/// Did an edit remove a node named `name`?
fn GraphDocument::contains_retired_node(
  self : GraphDocument,
  name : String,
) -> Bool {
  self.retired.contains(name)
}

///|
/// The document after `edits`, applied in order, as the next revision.
fn GraphDocument::edit(
  self : GraphDocument,
  edits : Array[PatchEdit],
) -> GraphDocument raise PatchError {
  self.apply([], edits)
}

///|
/// The document with each `(name, param, value)` of `params` set in order,
/// a later one over an earlier, then `edits` applied in order, as the next
/// revision. Every name of `params` names an entry and every value lies in
/// its parameter's domain.
fn GraphDocument::apply(
  self : GraphDocument,
  params : Array[(String, NodeParam, Double)],
  edits : Array[PatchEdit],
) -> GraphDocument raise PatchError {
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
