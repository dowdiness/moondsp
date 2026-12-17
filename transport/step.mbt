///|
/// A boundary in the playing loop or the end of this block.
/// A rest is a step with no payload. Offsets count samples from block start.
#valtype
#derive(Eq, Debug)
pub enum NextStep[T] {
  Step(index~ : Int32, offset~ : Int32, payload~ : T?)
  End
}

///|
pub extend NextStep with Eq::{equal, not_equal}

///|
pub extend NextStep with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// A track reuses this view. Read its fields before the next read or
/// block change. Call `next_step()` for a result you can keep.
pub struct StepView[T] {
  /// Index in the playing loop, including rests.
  mut index : Int32
  /// Sample offset from the start of this block.
  mut offset : Int32
  /// A rest has no payload.
  mut payload : T?
}

///|
fn[T] StepView::snapshot(self : StepView[T]) -> NextStep[T] {
  Step(index=self.index, offset=self.offset, payload=self.payload)
}
