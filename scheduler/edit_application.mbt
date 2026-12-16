///|
/// What an active-voice effect did, with or without snapshot queuing: the
/// effect call writes it in place, so make one off the audio thread and
/// reuse it.
///
/// `retuned_voice_count` counts voices successfully controlled by Retune.
/// `detached_note_count` counts note records removed from scheduler tracking by
/// Release or Kill, not voices destroyed in the pool. Release tails may still
/// sound after detachment. Each effect leaves the other counter at zero.
#derive(Eq, Debug)
pub struct ActiveVoiceEffectOutcome {
  mut retuned_voice_count : Int32
  mut detached_note_count : Int32
}

///|
pub extend ActiveVoiceEffectOutcome with Eq::{not_equal, equal}

///|
pub extend ActiveVoiceEffectOutcome with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
/// An outcome with both counts at zero.
pub fn ActiveVoiceEffectOutcome::ActiveVoiceEffectOutcome() -> ActiveVoiceEffectOutcome {
  { retuned_voice_count: 0, detached_note_count: 0, }
}

///|
fn ActiveVoiceEffectOutcome::record(
  self : ActiveVoiceEffectOutcome,
  retuned~ : Int32,
  detached~ : Int32,
) -> Unit {
  self.retuned_voice_count = retuned
  self.detached_note_count = detached
}

///|
/// Apply `effect` to the voices `scope` selects, then queue `snapshot`, or
/// change nothing and queue nothing; see `apply_pattern_voice_effect`.
pub fn OfflineRenderer::queue_pattern_snapshot_effect(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  scope : PatternVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus raise FitError {
  self.check_fits(snapshot, self.tempo())
  let status = self.apply_pattern_voice_effect(scope, effect, outcome)
  guard status is Applied else { return status }
  self.playback_state.queue(snapshot.raw)
  Applied
}

///|
/// Apply `effect` to the voices `scope` selects, then queue `snapshot`, or
/// change nothing and queue nothing; see `apply_song_voice_effect`.
pub fn OfflineRenderer::queue_song_snapshot_effect(
  self : OfflineRenderer,
  snapshot : PlaybackSnapshot,
  scope : SongVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus raise FitError {
  self.check_fits(snapshot, self.tempo())
  let status = self.apply_song_voice_effect(scope, effect, outcome)
  guard status is Applied else { return status }
  self.playback_state.queue(snapshot.raw)
  Applied
}
