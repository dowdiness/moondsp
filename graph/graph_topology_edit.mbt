///|
/// Input slot selector for fixed-length topology rewiring.
#derive(Eq, Debug)
pub(all) enum GraphTopologyInputSlot {
  Input0
  Input1
}

///|
pub extend GraphTopologyInputSlot with Eq::{not_equal, equal}

///|
pub extend GraphTopologyInputSlot with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// A topology edit of a `GraphDocument`, addressing nodes by name.
pub(all) enum GraphTopologyEdit {
  ReplaceNode(String, DspNode)
  RewireInput(String, GraphTopologyInputSlot, String)
  InsertNode(String, DspNode, String, GraphTopologyInputSlot)
  DeleteNode(String, String, GraphTopologyInputSlot, String)
  InsertChain(Array[(String, DspNode)], String, GraphTopologyInputSlot)
  DeleteChain(String, String, String, GraphTopologyInputSlot, String)
}

///|
/// Replace the node named `node`, including its kind and input wiring.
pub fn GraphTopologyEdit::replace_node(
  node : String,
  replacement : DspNode,
) -> GraphTopologyEdit {
  ReplaceNode(node, replacement)
}

///|
/// Rewire one input of the node named `node` to the node named `source`.
pub fn GraphTopologyEdit::rewire_input(
  node : String,
  slot : GraphTopologyInputSlot,
  source : String,
) -> GraphTopologyEdit {
  RewireInput(node, slot, source)
}

///|
/// Add the unary `node`, named `name`, into input `slot` of the node named
/// `retarget`: the new node reads what that input read, and the input reads
/// the new node. The names `node` itself gives its inputs are not used.
pub fn GraphTopologyEdit::insert_node(
  name : String,
  node : DspNode,
  retarget~ : String,
  slot~ : GraphTopologyInputSlot,
) -> GraphTopologyEdit {
  InsertNode(name, node, retarget, slot)
}

///|
/// Remove the unary node named `node`, whose one consumer is input `slot` of
/// the node named `retarget`; that input reads the node named `replacement`.
pub fn GraphTopologyEdit::delete_node(
  node : String,
  retarget~ : String,
  slot~ : GraphTopologyInputSlot,
  replacement~ : String,
) -> GraphTopologyEdit {
  DeleteNode(node, retarget, slot, replacement)
}

///|
/// Add a chain of unary nodes into input `slot` of the node named
/// `retarget`: the first reads what that input read, each next node reads the
/// one before, and the input reads the last. The names the nodes themselves
/// give their inputs are not used.
pub fn GraphTopologyEdit::insert_chain(
  chain : Array[(String, DspNode)],
  retarget~ : String,
  slot~ : GraphTopologyInputSlot,
) -> GraphTopologyEdit {
  InsertChain(chain, retarget, slot)
}

///|
/// Remove the chain of unary nodes from `start` to `end`, each feeding the
/// next, whose one consumer is input `slot` of the node named `retarget`;
/// that input reads the node named `replacement`.
pub fn GraphTopologyEdit::delete_chain(
  start~ : String,
  end~ : String,
  retarget~ : String,
  slot~ : GraphTopologyInputSlot,
  replacement~ : String,
) -> GraphTopologyEdit {
  DeleteChain(start, end, retarget, slot, replacement)
}

///|
fn GraphTopologyInputSlot::to_staging(
  self : GraphTopologyInputSlot,
) -> @staging.GraphTopologyInputSlot {
  match self {
    Input0 => @staging.GraphTopologyInputSlot::Input0
    Input1 => @staging.GraphTopologyInputSlot::Input1
  }
}

///|
fn graph_topology_input_slot_from_staging(
  slot : @staging.GraphTopologyInputSlot,
) -> GraphTopologyInputSlot {
  match slot {
    @staging.GraphTopologyInputSlot::Input0 => GraphTopologyInputSlot::Input0
    @staging.GraphTopologyInputSlot::Input1 => GraphTopologyInputSlot::Input1
  }
}

///|
/// This node with each named input at placeholder position 0: its shape
/// (which inputs it has), for queries and for edits that rewire it.
fn DspNode::shape(self : DspNode) -> @model.DspNode {
  @model.node_with_inputs(
    self.body,
    input0=if self.input0 is Some(_) { 0 } else { -1 },
    input1=if self.input1 is Some(_) { 0 } else { -1 },
  )
}

///|
/// Apply `edit` to the internal document `raw`.
fn GraphTopologyEdit::apply_to(
  self : GraphTopologyEdit,
  raw : @authoring.GraphDocument,
) -> @authoring.GraphDocument raise @authoring.GraphDocumentError {
  match self {
    ReplaceNode(node, replacement) =>
      raw.replace_node(node, replacement.resolve(raw.names()))
    RewireInput(node, slot, source) =>
      raw.rewire_input(node, slot.to_staging(), source)
    InsertNode(name, node, retarget, slot) =>
      raw.insert_node(name, node.shape(), retarget, slot.to_staging())
    DeleteNode(node, retarget, slot, replacement) =>
      raw.delete_node(node, retarget, slot.to_staging(), replacement)
    InsertChain(chain, retarget, slot) =>
      raw.insert_chain(
        chain.map(entry => entry.0),
        chain.map(entry => entry.1.shape()),
        retarget,
        slot.to_staging(),
      )
    DeleteChain(start, end, retarget, slot, replacement) =>
      raw.delete_chain(start, end, retarget, slot.to_staging(), replacement)
  }
}
