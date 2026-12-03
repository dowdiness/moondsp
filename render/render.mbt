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
#derive(Eq, Debug)
pub suberror RenderError {
  Admission(@player.AdmissionError)
  Faulted(@player.FaultReason)
}

///|
pub fn RenderError::message(self : RenderError) -> String {
  match self {
    Admission(error) => error.message()
    Faulted(reason) => reason.message()
  }
}

///|
pub fn render(
  player : @player.Player,
  score : @player.Score,
  frames : Frames,
) -> ReadOnlyArray[Double] raise RenderError {
  player.restart(score) catch {
    error => raise Admission(error)
  }
  let block_size = player.block_size()
  let samples = Array::make(frames.count * 2, 0.0)
  for start = 0; start < frames.count; start = start + block_size {
    if player.process() is Some(reason) {
      raise Faulted(reason)
    }
    for i in 0..<@cmp.minimum(block_size, frames.count - start) {
      samples[(start + i) * 2] = player.left_sample(i)
      samples[(start + i) * 2 + 1] = player.right_sample(i)
    }
  }
  ReadOnlyArray::from_array(samples)
}
