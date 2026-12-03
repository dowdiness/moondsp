///|
#derive(Eq, Debug)
pub struct PatternVoiceScope {
  priv raw : @model.PatternVoiceScope
}

///|
pub extend PatternVoiceScope with Eq::{not_equal, equal}

///|
pub extend PatternVoiceScope with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn PatternVoiceScope::node(
  node : @identity.PatternNodeId,
) -> PatternVoiceScope {
  { raw: @model.PatternVoiceScope(node), }
}

///|
#derive(Eq, Debug)
pub struct SongVoiceScope {
  priv raw : @model.SongVoiceScope
}

///|
pub extend SongVoiceScope with Eq::{not_equal, equal}

///|
pub extend SongVoiceScope with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn SongVoiceScope::occurrence(
  occurrence : @identity.OccurrenceId,
) -> SongVoiceScope {
  { raw: @model.SongVoiceScope::Occurrence(occurrence), }
}

///|
pub fn SongVoiceScope::section(section : @identity.SectionId) -> SongVoiceScope {
  { raw: @model.SongVoiceScope::Section(section), }
}

///|
pub fn SongVoiceScope::layer(
  section : @identity.SectionId,
  layer : @identity.SectionLayerId,
) -> SongVoiceScope {
  { raw: @model.SongVoiceScope::Layer(section, layer), }
}

///|
/// Staged controls for the voices of one instrument, addressed by the slots
/// of that instrument's pool (`BoundVoicePool::slot`).
pub struct VoiceControlBatch {
  priv instrument : Int32
  priv controls : @moondsp.ControlBatch[@moondsp.Control]
}

///|
/// `instrument` is an index into the scheduler's instrument list.
pub fn VoiceControlBatch::VoiceControlBatch(
  instrument~ : Int32,
  first : (@moondsp.ControlSlot, Double),
  rest~ : Array[(@moondsp.ControlSlot, Double)] = [],
) -> VoiceControlBatch {
  let controls = @moondsp.ControlBatch(rest.length() + 1)
  controls.push(first.0, first.1)
  for control in rest {
    controls.push(control.0, control.1)
  }
  { instrument, controls, }
}

///|
pub(all) enum ActiveVoiceEffect {
  Release
  Kill
  Retune(VoiceControlBatch)
}

///|
fn PatternScheduler::apply_matching_voice_effect_result(
  self : PatternScheduler,
  matches : (@model.VoiceOrigin) -> Bool,
  effect : ActiveVoiceEffect,
) -> Result[ActiveVoiceEffectOutcome, @moondsp.VoiceControlError] {
  match effect {
    Release =>
      Ok({
        retuned_voice_count: 0,
        detached_note_count: self.active_notes.remove_matching(
          matches,
          self.pools,
          kill=false,
        ),
      })
    Kill =>
      Ok({
        retuned_voice_count: 0,
        detached_note_count: self.active_notes.remove_matching(
          matches,
          self.pools,
          kill=true,
        ),
      })
    Retune(batch) => {
      let voices = self.active_notes.matching_voices(
        matches,
        batch.instrument,
        self.pools,
      )
      match @moondsp.apply_controls_to_voices(voices, batch.controls) {
        Some(error) => Err(error)
        None =>
          Ok({ retuned_voice_count: voices.length(), detached_note_count: 0, })
      }
    }
  }
}

///|
pub fn PatternScheduler::apply_pattern_voice_effect_result(
  self : PatternScheduler,
  scope : PatternVoiceScope,
  effect : ActiveVoiceEffect,
) -> Result[ActiveVoiceEffectOutcome, @moondsp.VoiceControlError] {
  self.apply_matching_voice_effect_result(
    source => source.matches_pattern_scope(scope.raw),
    effect,
  )
}

///|
pub fn PatternScheduler::apply_song_voice_effect_result(
  self : PatternScheduler,
  scope : SongVoiceScope,
  effect : ActiveVoiceEffect,
) -> Result[ActiveVoiceEffectOutcome, @moondsp.VoiceControlError] {
  self.apply_matching_voice_effect_result(
    source => source.matches_song_scope(scope.raw),
    effect,
  )
}
