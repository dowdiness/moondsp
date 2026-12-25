///|
/// A capture borrows playback and advances its musical cursor. An export
/// owns the performance and may end its score independently of its audio.
pub(all) enum Recording {
  Capture(@cuts.Span)
  Export(@cuts.Window)
}

///|
fn Recording::window(self : Recording) -> @cuts.Window {
  match self {
    Capture(cut) => cut.window()
    Export(window) => window
  }
}

///|
pub(all) suberror TakeError {
  Faulted(@player.FaultReason)
  RejectedNotes(Int32)
}

///|
pub struct Take {
  priv player : @player.Player
  priv recording : Recording
  priv recorder : Recorder
  priv initial_rejections : Int32
}

///|
pub fn Take::Take(player : @player.Player, recording : Recording) -> Take {
  let take : Take = {
    player,
    recording,
    recorder: Recorder(recording.window()),
    initial_rejections: player.rejected_notes(),
  }
  // At low sample rates several cycle boundaries can share one sample.
  // The cut is then complete before the first read.
  take.commit_if_complete()
  take
}

///|
pub fn Take::written(self : Take) -> Int32 {
  self.recorder.written
}

///|
fn Take::commit_if_complete(self : Take) -> Unit {
  if self.recording is Capture(cut) && self.recorder.written == cut.frames {
    @cuts.Cursor::commit(self.player, cut)
  }
}

///|
pub fn Take::next_block(
  self : Take,
  max_frames? : Int32,
) -> Bool raise TakeError {
  let window = self.recording.window()
  let capacity = match max_frames {
    Some(limit) => self.player.block_size().min(limit)
    None => self.player.block_size()
  }
  let size = window.next_block(self.player, self.recorder.written, capacity)
  guard size > 0 else { return false }
  if self.player.process(up_to=size) is Some(reason) {
    raise Faulted(reason)
  }
  self.recorder.append(self.player.output())
  // The clock has consumed these samples even if the host observing this
  // final block aborts or the take later reports rejected notes.
  self.commit_if_complete()
  true
}

///|
pub fn Take::finish(
  self : Take,
  frames~ : Int32 = self.recording.window().frames,
) -> ArrayView[Float] raise TakeError {
  let dropped = self.player.rejected_notes() - self.initial_rejections
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  self.recorder.finish(frames)
}

///|
pub fn record(
  player : @player.Player,
  recording : Recording,
) -> ArrayView[Float] raise TakeError {
  let take = Take(player, recording)
  while take.next_block() {
    ()
  }
  take.finish()
}

///|
pub async fn record_with_blocks(
  player : @player.Player,
  recording : Recording,
  after_block : async () -> Unit,
) -> ArrayView[Float] {
  let take = Take(player, recording)
  while take.next_block() {
    after_block()
  }
  take.finish()
}
