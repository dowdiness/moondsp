///|
/// One step of the playing loop. A track reuses its view: copy the fields you
/// want to keep before the next read.
pub struct StepView[T] {
  /// Index in the playing loop, including rests.
  mut index : Int32
  /// Sample offset from the start of this block.
  mut offset : Int32
  /// A rest has no payload.
  mut payload : T?
}
