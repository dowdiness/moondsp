///|
#derive(Eq, Debug)
pub suberror CaptureError {
  InvalidLength(Length)
  Faulted(@player.FaultReason)
  RejectedNotes(Int32)
}

///|
pub fn CaptureError::message(self : CaptureError) -> String {
  RenderError::from_capture(self).message()
}

///|
/// An owned stereo recording. The samples outlive the player and its buffers.
pub struct Audio {
  priv rate : Int32
  priv pcm : FixedArray[Float]
}

///|
pub fn Audio::sample_rate(self : Audio) -> Int32 {
  self.rate
}

///|
pub fn Audio::frames(self : Audio) -> Int32 {
  self.pcm.length() / 2
}

///|
/// Read-only, interleaved stereo samples, left channel first.
pub fn Audio::samples(self : Audio) -> ArrayView[Float] {
  self.pcm[:]
}

///|
/// Encode the recording as a stereo WAV, ready to write to a file.
pub fn Audio::wav(
  self : Audio,
  format~ : @wav.WavSampleFormat = PcmI16,
) -> Bytes raise @wav.WavError {
  @wav.encode_from_float(
    format~,
    sample_rate=self.rate,
    channels=2,
    samples=self.samples(),
  )
}

///|
/// Only this builder writes to the array, before the completed audio escapes.
priv struct Recorder {
  audio : Audio
  mut written : Int32
  initial_rejections : Int32
  cut : @cuts.Span
}

///|
fn Recorder::Recorder(
  rate : Int32,
  cut : @cuts.Span,
  initial_rejections : Int32,
) -> Recorder {
  {
    audio: { rate, pcm: FixedArray::make(cut.frames * 2, 0.0), },
    written: 0,
    initial_rejections,
    cut,
  }
}

///|
/// A take succeeds only if every requested note was accepted. An earlier
/// refusal belongs to its own take. Silence itself is valid music.
fn Recorder::finish(
  self : Recorder,
  rejections : Int32,
) -> Audio raise CaptureError {
  let dropped = rejections - self.initial_rejections
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  self.audio
}

///|
fn capture_interval(
  player : @player.Player,
  length : Length,
) -> @cuts.Span raise CaptureError {
  let rate = player.sample_rate()
  length
  .endpoint(rate)
  .measure(rate, player.tempo(), credit=@cuts.Cursor::excess(player)) catch {
    InvalidDuration(value) => raise InvalidLength(value)
  }
}

///|
fn Recorder::for_player(
  player : @player.Player,
  length : Length,
) -> Recorder raise CaptureError {
  let rate = player.sample_rate()
  let cut = capture_interval(player, length)
  // On a custom clock several cycle boundaries can share one sample.
  // Such an interval is complete already, with no block to copy.
  if cut.frames == 0 {
    @cuts.Cursor::commit(player, cut)
  }
  Recorder(rate.hz().to_int(), cut, player.rejected_notes())
}

///|
fn Recorder::append(self : Recorder, block : @moondsp.StereoView) -> Unit {
  let left = block.left()
  let right = block.right()
  let count = block.length()
  for i in 0..<count {
    self.audio.pcm[(self.written + i) * 2] = left[i]
    self.audio.pcm[(self.written + i) * 2 + 1] = right[i]
  }
  self.written += count
}

///|
fn Recorder::next_block(
  self : Recorder,
  player : @player.Player,
) -> Bool raise CaptureError {
  let remaining = self.cut.frames - self.written
  guard remaining > 0 else { return false }
  if player.process(up_to=remaining) is Some(reason) {
    raise Faulted(reason)
  }
  self.append(player.output())
  // The transport has already consumed these samples, even if a host
  // observing this final block aborts before the recording is returned.
  if self.written == self.cut.frames {
    @cuts.Cursor::commit(player, self.cut)
  }
  true
}

///|
/// Capture from the current position at the player's current tempo. The last
/// block ends exactly at the cut so consecutive captures are continuous.
/// RejectedNotes counts refusals in this interval after consuming the take.
/// Call a cue's start() first to record from the beginning.
pub fn capture(
  player : @player.Player,
  length : Length,
) -> Audio raise CaptureError {
  Recorder::for_player(player, length).record(player)
}

///|
fn Recorder::record(
  self : Recorder,
  player : @player.Player,
) -> Audio raise CaptureError {
  while self.next_block(player) {
    ()
  }
  self.finish(player.rejected_notes())
}

///|
/// Capture from the current position, yielding to the host after each block
/// copied, including a partial final block. Keep the player exclusive until
/// this returns. A host error stops capture before processing another block.
pub async fn capture_with_blocks(
  player : @player.Player,
  length : Length,
  after_block : async () -> Unit,
) -> Audio {
  let recorder = Recorder::for_player(player, length)
  while recorder.next_block(player) {
    after_block()
  }
  recorder.finish(player.rejected_notes())
}
