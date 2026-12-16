///|
/// Stage the next prepared playback snapshot. Pattern and song snapshots use
/// the same pending slot; if several edits arrive before the next audio block,
/// only the latest successfully prepared snapshot commits.
pub fn OfflineRenderer::queue_playback_snapshot(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
) -> Unit raise FitError {
  self.check_fits(snapshot, self.tempo())
  self.playback_state.queue(snapshot.raw)
}
