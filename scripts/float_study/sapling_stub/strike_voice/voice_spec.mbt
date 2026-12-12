///|
/// Sapling's `@strike_voice.VoiceSpec` (instruments/strike/voice at 38ac873):
/// the same fields and labelled constructor, and `pub`, so a record literal is
/// refused here as there.
pub struct VoiceSpec {
  frequency_hz : Double
  ratio : Double
  index_rad : Double
  decay_s : Double
  depth_decay_share : Double
  pitch_drop_semitones : Double
  drive : Double
}

///|
pub fn VoiceSpec::VoiceSpec(
  frequency_hz~ : Double,
  ratio~ : Double,
  index_rad~ : Double,
  decay_s~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_semitones~ : Double,
  drive~ : Double,
) -> VoiceSpec {
  {
    frequency_hz,
    ratio,
    index_rad,
    decay_s,
    depth_decay_share,
    pitch_drop_semitones,
    drive,
  }
}

///|
/// Stands in for Sapling's `@strike_rhythm.Sound`, of which the parts name
/// `Kick` and `Snare`.
pub(all) enum Hit {
  Kick
  Snare
}

///|
/// Stands in for Sapling's `@strike_rhythm.Patch`: only `voice_spec`.
pub(all) struct Patch {
  kick : VoiceSpec
}

///|
pub fn Patch::voice_spec(self : Patch, hit : Hit) -> VoiceSpec {
  ignore(hit)
  self.kick
}
