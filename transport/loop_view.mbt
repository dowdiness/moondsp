///|
/// A live view of an editable loop. Create it once before playback.
/// WasmGC allocates a slice for each possible length here, so readers
/// that only need individual steps can skip this cost entirely.
#cfg(target="wasm-gc")
struct LoopView[T] {
  source : Steps[T]
  prefixes : FixedArray[ArrayView[T?]]
}

///|
#cfg(target="wasm-gc")
pub fn[T] LoopView::LoopView(source : Steps[T]) -> LoopView[T] {
  {
    source,
    prefixes: FixedArray::makei(source.max_steps(), i => source.authored[:i + 1]),
  }
}

///|
/// Read the active steps without allocating. The slice keeps its current
/// length and reflects edits to the underlying slots.
#cfg(target="wasm-gc")
pub fn[T] LoopView::read(self : LoopView[T]) -> ArrayView[T?] {
  self.prefixes[self.source.length() - 1]
}

///|
/// A live view of an editable loop. Create it once before playback.
#cfg(not(target="wasm-gc"))
struct LoopView[T] {
  source : Steps[T]
}

///|
#cfg(not(target="wasm-gc"))
pub fn[T] LoopView::LoopView(source : Steps[T]) -> LoopView[T] {
  { source, }
}

///|
/// Read the active steps without allocating. The slice keeps its current
/// length and reflects edits to the underlying slots.
#cfg(not(target="wasm-gc"))
pub fn[T] LoopView::read(self : LoopView[T]) -> ArrayView[T?] {
  self.source.authored[:self.source.length()]
}
