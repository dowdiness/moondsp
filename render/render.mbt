///|
#derive(Eq, Debug)
pub suberror CaptureError {
  InvalidLength(Length)
  Faulted(@player.FaultReason)
  RejectedNotes(Int32)
}

///|
pub impl Show for CaptureError with fn output(self, logger) {
  Show::output(RenderError::from_capture(self), logger)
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
fn measure_capture(
  player : @player.Player,
  length : Length,
) -> @cuts.Span raise InvalidDuration {
  let rate = player.sample_rate()
  length
  .endpoint(rate)
  .measure(rate, player.tempo(), credit=@cuts.Cursor::excess(player))
}

///|
fn capture_interval(
  player : @player.Player,
  length : Length,
) -> @cuts.Span raise CaptureError {
  measure_capture(player, length) catch {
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

///|
/// One exact-frame live instrument control update scheduled during offline
/// capture.
pub(all) struct ControlEvent {
  /// Zero-based frame offset from the start of the capture window.
  frame : Int32
  handle : @player.InstrumentControlHandle
  value : Double
}

///|
/// Why `replay` failed.
#non_exhaustive
#derive(Eq, Debug)
pub suberror ReplayError {
  /// `length` must measure 0 to `MAX_FRAMES` stereo frames.
  InvalidLength(Length)
  /// Control event at index `i` has a negative frame offset or precedes the
  /// previous event.
  UnorderedEvent(Int32)
  /// Control event at index `i` has a frame offset at or beyond `frames`.
  EventOutOfRange(Int32, Int32, Int32)
  /// Control event at index `i` was rejected by `Player::set_control`.
  ControlRejected(Int32, @moondsp.ControlStatus)
  /// Playback faulted while rendering.
  Faulted(@player.FaultReason)
  /// Notes were rejected during the captured window.
  RejectedNotes(Int32)
}

///|
pub impl Show for ReplayError with fn output(self, logger) {
  match self {
    InvalidLength(value) => logger.write_string(value.problem())
    UnorderedEvent(index) =>
      logger.write_string(
        "control event at index \{index} must have a non-negative, non-decreasing frame offset",
      )
    EventOutOfRange(index, frame, total) =>
      logger.write_string(
        "control event at index \{index} at frame \{frame} is outside capture window 0..<\{total}",
      )
    ControlRejected(index, status) =>
      logger.write_string(
        "control event at index \{index} was rejected: \{status}",
      )
    Faulted(reason) => Show::output(reason, logger)
    RejectedNotes(count) =>
      logger.write_string("\{count} note(s) rejected during capture")
  }
}

///|
/// Capture `length` of stereo audio from `player`, applying each `ControlEvent`
/// at its exact frame offset via block splitting so the rendered PCM is
/// invariant to `player.block_size()`.
pub fn replay(
  player : @player.Player,
  length : Length,
  events~ : ArrayView[ControlEvent] = [][:],
) -> Audio raise ReplayError {
  let span = measure_capture(player, length) catch {
    InvalidDuration(value) => raise InvalidLength(value)
  }
  let frames = span.frames
  let mut prev_frame = 0
  for i in 0..<events.length() {
    let f = events[i].frame
    guard f >= 0 && (i == 0 || f >= prev_frame) else { raise UnorderedEvent(i) }
    guard f < frames else { raise EventOutOfRange(i, f, frames) }
    prev_frame = f
  }
  let rejected_before = player.rejected_notes()
  let pcm : Array[Float] = Array(capacity=frames * 2)
  let block_size = player.block_size()
  let mut cursor = 0
  let mut ev_idx = 0
  while cursor < frames {
    while ev_idx < events.length() && events[ev_idx].frame == cursor {
      let ev = events[ev_idx]
      let status = player.set_control(ev.handle, ev.value)
      guard status is Applied else { raise ControlRejected(ev_idx, status) }
      ev_idx += 1
    }
    let mut next_stop = cursor + block_size
    if next_stop > frames {
      next_stop = frames
    }
    if ev_idx < events.length() && events[ev_idx].frame < next_stop {
      next_stop = events[ev_idx].frame
    }
    let chunk = next_stop - cursor
    if player.process(up_to=chunk) is Some(reason) {
      raise Faulted(reason)
    }
    let out = player.output()
    let left = out.left()
    let right = out.right()
    for i in 0..<out.length() {
      pcm.push(left[i])
      pcm.push(right[i])
    }
    cursor = next_stop
  }
  @cuts.Cursor::commit(player, span)
  let rejected = player.rejected_notes() - rejected_before
  if rejected > 0 {
    raise RejectedNotes(rejected)
  }
  { rate: player.sample_rate().hz().to_int(), pcm: pcm[:], }
}
