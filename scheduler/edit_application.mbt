///|
/// What an effect did to the current voices. Each call writes the result
/// in place, so create it off the audio thread and reuse it.
///
/// `retuned_voice_count` counts voices successfully controlled by Retune.
/// `detached_note_count` counts note records detached by Release or Silence.
/// A release tail may still sound after detachment. Each effect leaves
/// the other counter at zero.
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
/// Apply `effect` to the selected pattern voices now and queue the music
/// for the next block. A refused edit leaves both unchanged.
pub fn[M : Playable] OfflineRenderer::queue_pattern_edit(
  self : OfflineRenderer,
  music : M,
  scope : PatternVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus raise FitError {
  let snapshot = self.checked_snapshot(music, self.tempo())
  let status = self.apply_pattern_voice_effect(scope, effect, outcome)
  guard status is Applied else { return status }
  self.playback_state.queue(snapshot.raw)
  Applied
}

///|
/// Apply `effect` to the selected song voices now and queue the music
/// for the next block. A refused edit leaves both unchanged.
pub fn[M : Playable] OfflineRenderer::queue_song_edit(
  self : OfflineRenderer,
  music : M,
  scope : SongVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus raise FitError {
  let snapshot = self.checked_snapshot(music, self.tempo())
  let status = self.apply_song_voice_effect(scope, effect, outcome)
  guard status is Applied else { return status }
  self.playback_state.queue(snapshot.raw)
  Applied
}
