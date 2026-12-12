///|
pub struct Frames {
  priv count : Int32
}

///|
#derive(Debug)
pub suberror FramesOutOfRange

///|
pub extend FramesOutOfRange with @moonbitlang/core/debug.Debug::{to_repr}

///|
const MAX_FRAMES : Int64 = 1073741823L

///|
pub fn Frames::Frames(count : Int64) -> Frames raise FramesOutOfRange {
  guard count >= 0L && count <= MAX_FRAMES else { raise FramesOutOfRange }
  { count: count.to_int(), }
}

///|
pub fn Frames::count(self : Frames) -> Int32 {
  self.count
}

///|
#derive(Eq, Debug)
pub suberror RenderError {
  Faulted(@player.FaultReason)
}

///|
pub fn RenderError::message(self : RenderError) -> String {
  let Faulted(reason) = self
  reason.message()
}

///|
pub fn render(
  cue : @player.Cue,
  frames : Frames,
) -> ReadOnlyArray[Float] raise RenderError {
  let player = cue.start() catch {
    StartFaulted(reason) => raise Faulted(reason)
  }
  let block_size = player.block_size()
  let samples : Array[Float] = Array::make(frames.count * 2, 0.0)
  for start = 0; start < frames.count; start = start + block_size {
    if player.process() is Some(reason) {
      raise Faulted(reason)
    }
    let out = player.output()
    let left = out.left()
    let right = out.right()
    for i in 0..<@cmp.minimum(block_size, frames.count - start) {
      samples[(start + i) * 2] = left[i]
      samples[(start + i) * 2 + 1] = right[i]
    }
  }
  ReadOnlyArray::from_array(samples)
}
