///|
/// Public API facade for pure sound/patch authoring (`dowdiness/moondsp/sound_bank`).
/// Module-internal score-text and player plumbing stays in `internal/sound_bank`.
pub using @bank {
  type Envelope,
  type Filter,
  type VoicePatchError,
  type VoicePatch,
  type InstrumentControl,
  type InstrumentBuilder,
  type BodyBuilder,
  type NoteVoice,
  type SamplerVoice,
  type SoundsError,
  type Sounds,
  shape_voice,
  score_filters,
}
