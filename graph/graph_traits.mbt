///|
/// Capability trait for compile-time constant folding.
pub(open) trait NodeFoldable {
  fn is_foldable(Self) -> Bool
  fn fold_value(Self, Double, Double) -> Double
}

///|
/// Capability trait for stateful node identification.
pub(open) trait NodeStateful {
  fn is_stateful(Self) -> Bool
}

///|
/// Capability trait for topology editing queries.
pub(open) trait NodeEditable: NodeFoldable {
  fn can_insert_after(Self) -> Bool
  fn can_delete(Self) -> Bool
}

///|
pub impl NodeFoldable for DspNode with fn is_foldable(self) -> Bool {
  @model.node_is_foldable(self.shape())
}

///|
pub extend DspNode with NodeFoldable::{is_foldable, fold_value}

///|
pub impl NodeFoldable for DspNode with fn fold_value(
  self,
  input0 : Double,
  input1 : Double,
) -> Double {
  @model.node_fold_value(self.shape(), input0, input1)
}

///|
pub impl NodeStateful for DspNode with fn is_stateful(self) -> Bool {
  @model.node_is_stateful(self.shape())
}

///|
pub extend DspNode with NodeStateful::{is_stateful}

///|
pub impl NodeEditable for DspNode with fn can_insert_after(self) -> Bool {
  @model.node_can_insert_after(self.shape())
}

///|
pub extend DspNode with NodeEditable::{can_insert_after, can_delete}

///|
pub impl NodeEditable for DspNode with fn can_delete(self) -> Bool {
  @model.node_can_delete(self.shape())
}
