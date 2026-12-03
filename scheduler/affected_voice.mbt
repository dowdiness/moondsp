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
/// of that instrument's pool (`VoicePool::slot`).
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
fn PatternScheduler::apply_matching_voice_effect(
  self : PatternScheduler,
  matches : (@model.VoiceOrigin) -> Bool,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceControlError? {
  match effect {
    Release | Kill => {
      let detached = self.active_notes.remove_matching(
        matches,
        self.pools,
        kill=effect is Kill,
      )
      outcome.record(retuned=0, detached~)
    }
    Retune(batch) => {
      let voices = self.active_notes.matching_voices(
        matches,
        batch.instrument,
        self.pools,
      )
      if @moondsp.apply_controls_to_voices(voices, batch.controls)
        is Some(error) {
        return Some(error)
      }
      outcome.record(retuned=voices.length(), detached=0)
    }
  }
  None
}

///|
/// Apply `effect` to the voices `scope` selects, or change nothing. `None`
/// when applied, with the counts written to `outcome`; otherwise why a
/// retune was refused, with the details in the refusing pool's
/// `last_rejection`.
pub fn PatternScheduler::apply_pattern_voice_effect(
  self : PatternScheduler,
  scope : PatternVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceControlError? {
  self.apply_matching_voice_effect(
    source => source.matches_pattern_scope(scope.raw),
    effect,
    outcome,
  )
}

///|
/// Apply `effect` to the voices `scope` selects; see
/// `apply_pattern_voice_effect`.
pub fn PatternScheduler::apply_song_voice_effect(
  self : PatternScheduler,
  scope : SongVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceControlError? {
  self.apply_matching_voice_effect(
    source => source.matches_song_scope(scope.raw),
    effect,
    outcome,
  )
}
