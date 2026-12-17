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
priv struct PcmRender {
  player : @player.Player
  samples : FixedArray[Float]
  mut start : Int32
}

///|
fn PcmRender::PcmRender(
  cue : @player.Cue,
  frames : Frames,
) -> PcmRender raise RenderError {
  let player = cue.player
  cue.start() catch {
    StartFaulted(reason) => raise Faulted(reason)
  }
  { player, samples: FixedArray::make(frames.count * 2, 0.0), start: 0, }
}

///|
/// True exactly when a block was copied, including a partial final block.
fn PcmRender::copy_next(self : PcmRender) -> Bool raise RenderError {
  let { player, samples, start, } = self
  let remaining = samples.length() / 2 - start
  guard remaining > 0 else { return false }
  if player.process() is Some(reason) {
    raise Faulted(reason)
  }
  let out = player.output()
  let left = out.left()
  let right = out.right()
  let count = @cmp.minimum(player.block_size(), remaining)
  for i in 0..<count {
    samples[(start + i) * 2] = left[i]
    samples[(start + i) * 2 + 1] = right[i]
  }
  self.start += count
  true
}

///|
pub fn render(
  cue : @player.Cue,
  frames : Frames,
) -> ArrayView[Float] raise RenderError {
  let pcm = PcmRender(cue, frames)
  while pcm.copy_next() {
    ()
  }
  pcm.samples[:]
}

///|
/// Call the host outside process() after each copied block. Keep the cue's
/// player exclusive until this returns. A host error stops playback immediately.
pub async fn render_with_blocks(
  cue : @player.Cue,
  frames : Frames,
  after_block : async () -> Unit,
) -> ArrayView[Float] {
  let pcm = PcmRender(cue, frames)
  while pcm.copy_next() {
    after_block()
  }
  pcm.samples[:]
}
