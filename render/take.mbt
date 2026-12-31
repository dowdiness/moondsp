///|
/// A capture borrows playback and advances its musical cursor. An export
/// owns the performance and may end its score independently of its audio.
priv enum Recording {
  Capture(@cuts.Span)
  Export(Window)
}

///|
fn Recording::window(self : Recording) -> Window {
  match self {
    Capture(cut) => Window::of_span(cut)
    Export(window) => window
  }
}

///|
/// Why a take could not go on, or has no sound to give.
pub suberror TakeError {
  Faulted(@player.FaultReason)
  RejectedNotes(Int32)
}

///|
/// A recording that is being made, one block at a time.
struct Take {
  player : @player.Player
  recording : Recording
  recorder : Recorder
  initial_rejections : Int32
}

///|
fn Take::Take(player : @player.Player, recording : Recording) -> Take {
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
/// Start `cue` and play it up to the sample `from`, then record the window
/// from there. `song` is what the cue was compiled from.
///
/// The take ends the score where the window says, so it starts the
/// performance itself: there is none of the caller's to cut short. Leave the
/// player alone until the take is finished, except to look at what it plays.
pub fn Take::start(
  cue : @player.Cue,
  song : @song.Song,
  from~ : Int64,
  window : Window,
) -> (Take, @player.Lead) raise @player.StartError {
  let lead = cue.start_at(song, from)
  (Take(cue.player, Export(window)), lead)
}

///|
/// The frames recorded so far.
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
/// Record one block, of at most `max_frames`. False once there is no more.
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
/// The first `frames` of what was recorded, no more than `written`.
pub fn Take::finish(
  self : Take,
  frames~ : Int32 = self.recording.window().frames,
) -> ArrayView[Float] raise TakeError {
  let dropped = self.player.rejected_notes() - self.initial_rejections
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  self.recorder.finish(frames)
}

///|
fn record(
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
async fn record_with_blocks(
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
