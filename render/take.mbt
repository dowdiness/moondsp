///|
/// Records the next `span` of what a player plays, one block at a time.
priv struct Take {
  player : @player.Player
  span : @cuts.Span
  pcm : FixedArray[Float]
  mut written : Int32
  /// The notes refused before the first block.
  refused_before : Int32
}

///|
fn Take::Take(player : @player.Player, span : @cuts.Span) -> Take {
  let take : Take = {
    player,
    span,
    pcm: FixedArray::make(span.frames * 2, 0.0),
    written: 0,
    refused_before: player.rejected_notes(),
  }
  // At low sample rates several cycle boundaries can share one sample.
  // The cut is then complete before the first read.
  take.commit_if_complete()
  take
}

///|
fn Take::commit_if_complete(self : Take) -> Unit {
  if self.written == self.span.frames {
    @cuts.Cursor::commit(self.player, self.span)
  }
}

///|
/// Record a block of at most `max_frames`, which is positive. False once there is no more.
fn Take::next_block(
  self : Take,
  max_frames~ : Int32 = self.player.block_size(),
) -> Bool raise CaptureError {
  let size = (self.span.frames - self.written)
    .min(self.player.block_size())
    .min(max_frames)
  guard size > 0 else { return false }
  if self.player.process(up_to=size) is Some(reason) {
    raise Faulted(reason)
  }
  self.player.output().interleave(into=self.pcm, at=self.written)
  self.written += size
  // The clock has consumed these samples even if the host observing this
  // final block aborts or the take later reports rejected notes.
  self.commit_if_complete()
  true
}

///|
/// Call after the last block.
fn Take::finish(self : Take) -> Audio raise CaptureError {
  let refused = self.player.rejected_notes() - self.refused_before
  guard refused == 0 else { raise RejectedNotes(refused) }
  {
    sample_rate: self.player.sample_rate().hz().to_int(),
    samples: self.pcm[:],
  }
}

///|
fn record(
  player : @player.Player,
  span : @cuts.Span,
) -> Audio raise CaptureError {
  let take = Take(player, span)
  while take.next_block() {
    ()
  }
  take.finish()
}
