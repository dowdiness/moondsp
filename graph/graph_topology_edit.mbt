///|
/// A topology edit of a `GraphDocument`, addressing entries by name.
pub(all) enum GraphTopologyEdit {
  /// Add an entry at the end, wired by the node's own inputs.
  Insert(String, DspNode)
  /// The named entry becomes this node, wired by its own inputs.
  Replace(String, DspNode)
  /// Remove the entry; every input that read it reads its first input instead.
  Delete(String)
}

///|
/// Why a topology edit cannot apply to a document.
#derive(Debug, Eq)
pub(all) enum GraphTopologyEditError {
  UnknownNode(String)
  DuplicateNode(String)
  RetiredNode(String)
  UnknownInput(String, String)
  DeletedNodeHasNoInput(String)
}

///|
pub extend GraphTopologyEditError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphTopologyEditError with Eq::{not_equal, equal}

///|
pub impl Show for GraphTopologyEditError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphTopologyEditError with Show::{to_string, output}

///|
/// Apply this edit, edit `index` of its batch, to the entries and retired
/// names of a document's copy.
fn GraphTopologyEdit::apply_to(
  self : GraphTopologyEdit,
  entries : Map[String, @model.DspNode[String]],
  retired : Map[String, Bool],
  index : Int32,
) -> Unit raise GraphDocumentError {
  match self {
    Insert(name, node) => {
      guard is_node_name(name) else { raise InvalidNodeId(name) }
      guard !entries.contains(name) else {
        raise Topology(index, DuplicateNode(name))
      }
      guard !retired.contains(name) else {
        raise Topology(index, RetiredNode(name))
      }
      node.check_params(name)
      entries[name] = node.node
      if unknown_input(node.node, entries) is Some(input) {
        raise Topology(index, UnknownInput(name, input))
      }
    }
    Replace(name, node) => {
      guard entries.contains(name) else {
        raise Topology(index, UnknownNode(name))
      }
      node.check_params(name)
      if unknown_input(node.node, entries) is Some(input) {
        raise Topology(index, UnknownInput(name, input))
      }
      entries[name] = node.node
    }
    Delete(name) => {
      guard entries.get(name) is Some(deleted) else {
        raise Topology(index, UnknownNode(name))
      }
      let first = match deleted.inputs() {
        [input, ..] if input != name => Some(input)
        _ => None
      }
      entries.remove(name)
      let readers = entries
        .iter()
        .filter(entry => entry.1.inputs().contains(name))
        .to_array()
      match first {
        Some(source) =>
          for reader in readers {
            entries[reader.0] = @model.map_node_inputs(reader.1, input => {
              if input == name {
                source
              } else {
                input
              }
            })
          }
        None =>
          if !readers.is_empty() {
            raise Topology(index, DeletedNodeHasNoInput(name))
          }
      }
      retired[name] = true
    }
  }
}
