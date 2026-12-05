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
/// Staged controls for the voices of one pool, addressed by the slots of that
/// pool (`VoicePool::slot`), with room to choose every voice of the pool. Its
/// capacity is fixed when it is made, off the audio thread; restaging it and
/// retuning with it allocate nothing.
pub struct VoiceControlBatch {
  priv pool : PoolId
  priv controls : @moondsp.ControlBatch[@moondsp.Control]
  priv selection : @moondsp.VoiceSelection
}

///|
/// An empty batch for the voices of `pool`, taking up to `capacity` writes.
/// Aborts on a negative capacity.
pub fn VoiceControlBatch::VoiceControlBatch(
  pool~ : PoolId,
  capacity : Int32,
) -> VoiceControlBatch {
  {
    pool,
    controls: @moondsp.ControlBatch(capacity),
    selection: @moondsp.VoiceSelection(pool.owner.pools[pool.index]),
  }
}

///|
/// Empty the batch, and lift the poison of an overflow.
pub fn VoiceControlBatch::clear(self : VoiceControlBatch) -> Unit {
  self.controls.clear()
}

///|
/// Stage `value` for `slot`. A push past the capacity poisons the batch
/// until `clear`: each voice a retune with it selects then refuses it
/// (`BatchCapacityExceeded`).
pub fn VoiceControlBatch::push(
  self : VoiceControlBatch,
  slot : @moondsp.ControlSlot,
  value : Double,
) -> Unit {
  self.controls.push(slot, value)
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
      guard physical_equal(batch.pool.owner, self.owner) else {
        outcome.record(retuned=0, detached=0)
        return None
      }
      let selection = batch.selection
      selection.clear()
      if self.active_notes.select_voices(matches, batch.pool.index, selection)
        is Some(error) {
        return Some(error)
      }
      if selection.apply(batch.controls) is Some(error) {
        return Some(error)
      }
      outcome.record(retuned=selection.length(), detached=0)
    }
  }
  None
}

///|
/// Apply `effect` to the voices `scope` selects, or change nothing. `None`
/// when applied, with the counts written to `outcome`; otherwise why a
/// retune was refused, with the details in the refusing pool's
/// `last_rejection`. A retune of a pool this scheduler does not play selects
/// no voice.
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
