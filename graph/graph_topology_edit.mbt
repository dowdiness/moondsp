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
#derive(Debug)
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
pub impl Show for GraphTopologyEditError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphTopologyEditError with Show::{to_string, output}

///|
/// Apply this edit, edit `index` of its batch, to the internal document `raw`.
fn GraphTopologyEdit::apply_to(
  self : GraphTopologyEdit,
  raw : @authoring.GraphDocument,
  index : Int32,
) -> @authoring.GraphDocument raise GraphDocumentError {
  match self {
    Insert(name, node) => {
      guard @authoring.is_node_name(name) else { raise InvalidNodeId(name) }
      guard raw.position(name) < 0 else {
        raise Topology(index, DuplicateNode(name))
      }
      guard !raw.contains_retired_node(name) else {
        raise Topology(index, RetiredNode(name))
      }
      node.check_params(name)
      let end = raw.length()
      match
        by_position(node, input => {
          if input == name {
            end
          } else {
            raw.position(input)
          }
        }) {
        Ok(resolved) => raw.insert(name, resolved)
        Err(input) => raise Topology(index, UnknownInput(name, input))
      }
    }
    Replace(name, node) => {
      let position = raw.position(name)
      guard position >= 0 else { raise Topology(index, UnknownNode(name)) }
      node.check_params(name)
      match by_position(node, input => raw.position(input)) {
        Ok(resolved) => raw.replace(position, resolved)
        Err(input) => raise Topology(index, UnknownInput(name, input))
      }
    }
    Delete(name) => {
      let position = raw.position(name)
      guard position >= 0 else { raise Topology(index, UnknownNode(name)) }
      guard raw.delete(position) is Some(deleted) else {
        raise Topology(index, DeletedNodeHasNoInput(name))
      }
      deleted
    }
  }
}
