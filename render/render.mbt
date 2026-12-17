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
  priv pcm : ArrayView[Float]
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
  self.pcm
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
fn CaptureError::from_take(error : @take.TakeError) -> CaptureError {
  match error {
    Faulted(reason) => Faulted(reason)
    RejectedNotes(n) => RejectedNotes(n)
  }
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
/// Capture from the current position at the player's current tempo. The last
/// block ends exactly at the cut so consecutive captures are continuous.
/// RejectedNotes counts refusals in this interval after consuming the take.
/// Call a cue's start() first to record from the beginning.
pub fn capture(
  player : @player.Player,
  length : Length,
) -> Audio raise CaptureError {
  let cut = capture_interval(player, length)
  let pcm = @take.record(player, Capture(cut)) catch {
    error => raise CaptureError::from_take(error)
  }
  { rate: player.sample_rate().hz().to_int(), pcm, }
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
  let cut = capture_interval(player, length)
  let pcm = @take.record_with_blocks(player, Capture(cut), after_block) catch {
    @take.TakeError::_ as error => raise CaptureError::from_take(error)
    error => raise error
  }
  { rate: player.sample_rate().hz().to_int(), pcm, }
}
