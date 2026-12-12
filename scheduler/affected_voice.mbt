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
  priv controls : @moondsp.VoiceControlBatch[@moondsp.Control]
  priv selection : @moondsp.VoiceSelection[@control.Control]
}

///|
/// An empty batch for the voices of `pool`, taking up to `capacity` writes.
pub fn VoiceControlBatch::VoiceControlBatch(
  pool~ : PoolId,
  capacity~ : Int32,
) -> VoiceControlBatch raise @moondsp.ControlBatchError {
  {
    pool,
    controls: @moondsp.VoiceControlBatch(capacity~),
    selection: @moondsp.VoiceSelection(pool.owner.pools[pool.index]),
  }
}

///|
/// Empty the batch, and lift the poison of an overflow.
pub fn VoiceControlBatch::clear(self : VoiceControlBatch) -> Unit {
  self.controls.clear()
}

///|
/// Stage `value` for `slot`. Writing past capacity poisons the batch until
/// `clear` (`is_overflowed() == true`): each voice a retune with it selects
/// then refuses it (`CapacityExceeded`).
pub fn VoiceControlBatch::set(
  self : VoiceControlBatch,
  slot : @moondsp.VoiceControlHandle[@control.Control],
  value : Double,
) -> Unit {
  self.controls.set(slot, value)
}

///|
/// Number of staged entries.
pub fn VoiceControlBatch::length(self : VoiceControlBatch) -> Int32 {
  self.controls.length()
}

///|
/// Maximum number of entries this batch can hold.
pub fn VoiceControlBatch::capacity(self : VoiceControlBatch) -> Int32 {
  self.controls.capacity()
}

///|
/// Whether this batch has reached its capacity.
pub fn VoiceControlBatch::is_full(self : VoiceControlBatch) -> Bool {
  self.controls.is_full()
}

///|
/// Whether a write exceeded this batch's capacity since its last `clear`.
pub fn VoiceControlBatch::is_overflowed(self : VoiceControlBatch) -> Bool {
  self.controls.is_overflowed()
}

///|
pub(all) enum ActiveVoiceEffect {
  Release
  Silence
  Retune(VoiceControlBatch)
}

///|
fn[S : @model.VoiceScope] PatternScheduler::apply_matching_voice_effect(
  self : PatternScheduler,
  scope : S,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus {
  match effect {
    Release | Silence => {
      let detached = self.active_notes.remove_matching_scope(
        scope,
        self.pools,
        silence=effect is Silence,
      )
      outcome.record(retuned=0, detached~)
    }
    Retune(batch) => {
      guard physical_equal(batch.pool.owner, self.owner) else {
        outcome.record(retuned=0, detached=0)
        return Applied
      }
      let selection = batch.selection
      selection.clear()
      let selected = self.active_notes.select_voices_scope(
        scope,
        batch.pool.index,
        selection,
      )
      guard selected is Applied else { return selected }
      let applied = selection.apply(batch.controls)
      guard applied is Applied else { return applied }
      outcome.record(retuned=selection.length(), detached=0)
    }
  }
  Applied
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
) -> @moondsp.VoiceStatus {
  self.apply_matching_voice_effect(scope.raw, effect, outcome)
}

///|
/// Apply `effect` to the voices `scope` selects; see
/// `apply_pattern_voice_effect`.
pub fn PatternScheduler::apply_song_voice_effect(
  self : PatternScheduler,
  scope : SongVoiceScope,
  effect : ActiveVoiceEffect,
  outcome : ActiveVoiceEffectOutcome,
) -> @moondsp.VoiceStatus {
  self.apply_matching_voice_effect(scope.raw, effect, outcome)
}
