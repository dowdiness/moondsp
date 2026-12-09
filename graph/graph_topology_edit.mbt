///|
/// A topology edit of a `GraphDocument`, addressing entries by name.
pub(all) enum PatchEdit {
  /// Add an entry at the end, wired by the node's own inputs.
  Add(String, Node)
  /// The named entry becomes this node, wired by its own inputs.
  Replace(String, Node)
  /// Remove the entry; every input that read it reads its first input instead.
  Remove(String)
}

///|
/// Why a topology edit cannot apply to a document.
#derive(Debug, Eq)
pub(all) enum PatchEditError {
  InvalidNodeId(String)
  UnknownNode(String)
  DuplicateNode(String)
  RetiredNode(String)
  UnknownInput(String, String)
  RemovedNodeHasNoInput(String)
  /// The named node's parameter value lies outside its domain at every
  /// sample rate.
  InvalidParamValue(String, NodeParam, Double)
}

///|
pub extend PatchEditError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend PatchEditError with Eq::{not_equal, equal}

///|
pub impl Show for PatchEditError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchEditError with Show::{to_string, output}

///|
/// Raise `Edit(index, InvalidParamValue(..))` when a parameter of
/// `node`, named `name`, lies outside its domain.
fn check_edit_params(
  node : Node,
  name : String,
  index : Int32,
) -> Unit raise PatchError {
  if @model.invalid_param(node.node) is Some((param, value)) {
    raise Edit(index, InvalidParamValue(name, param, value))
  }
}

///|
/// Apply this edit, edit `index` of its batch, to the entries and retired
/// names of a document's copy.
fn PatchEdit::apply_to(
  self : PatchEdit,
  entries : Map[String, @model.DspNode[String]],
  retired : Map[String, Bool],
  index : Int32,
) -> Unit raise PatchError {
  match self {
    Add(name, node) => {
      guard is_node_name(name) else { raise Edit(index, InvalidNodeId(name)) }
      guard !entries.contains(name) else {
        raise Edit(index, DuplicateNode(name))
      }
      guard !retired.contains(name) else {
        raise Edit(index, RetiredNode(name))
      }
      check_edit_params(node, name, index)
      entries[name] = node.node
      if unknown_input(node.node, entries) is Some(input) {
        raise Edit(index, UnknownInput(name, input))
      }
    }
    Replace(name, node) => {
      guard entries.contains(name) else { raise Edit(index, UnknownNode(name)) }
      check_edit_params(node, name, index)
      if unknown_input(node.node, entries) is Some(input) {
        raise Edit(index, UnknownInput(name, input))
      }
      entries[name] = node.node
    }
    Remove(name) => {
      guard entries.get(name) is Some(deleted) else {
        raise Edit(index, UnknownNode(name))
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
            raise Edit(index, RemovedNodeHasNoInput(name))
          }
      }
      retired[name] = true
    }
  }
}
