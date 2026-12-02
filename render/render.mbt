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
pub fn render(
  player : @player.Player,
  score : @player.Score,
  frames : Frames,
) -> ReadOnlyArray[Double] raise @player.PlayerError {
  player.restart(score)
  let block_size = player.block_size()
  let left = @moondsp.AudioBuffer::filled(block_size)
  let right = @moondsp.AudioBuffer::filled(block_size)
  let samples = Array::make(frames.count * 2, 0.0)
  for start = 0; start < frames.count; start = start + block_size {
    if player.process(left, right) is Some(error) {
      raise error
    }
    for i in 0..<@cmp.minimum(block_size, frames.count - start) {
      samples[(start + i) * 2] = left.get(i)
      samples[(start + i) * 2 + 1] = right.get(i)
    }
  }
  ReadOnlyArray::from_array(samples)
}
