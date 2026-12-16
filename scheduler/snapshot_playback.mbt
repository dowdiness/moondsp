///|
/// Queue music for the next block, keeping the clock running. If several
/// edits arrive before then, only the latest accepted edit takes effect.
pub fn[M : Playable] OfflineRenderer::queue(
  self : OfflineRenderer,
  music : M,
) -> Unit raise FitError {
  let snapshot = self.checked_snapshot(music, self.tempo())
  self.playback_state.queue(snapshot.raw)
}
