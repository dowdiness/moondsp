///|
/// Whether `NextStep` carries a step boundary or the current block is exhausted.
#derive(Eq, Debug)
pub(all) enum StepStatus {
  Step
  Empty
}

///|
pub extend StepStatus with Eq::{not_equal, equal}

///|
pub extend StepStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Next step boundary crossed in the current audio block.
/// When `status` is `Step`, `index` is the slot index, `offset` is the
/// sample offset within the block, and `payload` is the slot's payload (or
/// `None` for a rest). When `status` is `Empty`, the block has no more steps.
#valtype
#derive(Eq, Debug)
pub struct NextStep[T] {
  status : StepStatus
  index : Int32
  offset : Int32
  payload : T?
}

///|
/// Whether the current block has no more step boundaries.
pub fn[T] NextStep::is_empty(self : NextStep[T]) -> Bool {
  self.status is Empty
}

///|
/// Next non-empty onset in the current audio block.
/// `payload` is `Some(value)` when an onset occurred at sample `offset`,
/// or `None` when the current block has no more onsets.
#valtype
#derive(Eq, Debug)
pub struct NextOnset[T] {
  offset : Int32
  payload : T?
}

///|
/// Whether the current block has no more onsets.
pub fn[T] NextOnset::is_empty(self : NextOnset[T]) -> Bool {
  self.payload is None
}
