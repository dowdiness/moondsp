///|
fn voice_pool_spec(
  voice : @sound_bank.VoicePatch,
  name : String,
  own : (@moondsp.PatchControl) -> @moondsp.Control,
) -> @scheduler.PoolSpec {
  {
    name,
    patch: voice.patch().rename_keys(own),
    body: voice.body().map(body => body.rename_keys(own)),
    voices: voice.voices(),
  }
}

///|
/// What a scheduler plays for these sounds, the shared sampler first. Declared controls
/// belong to one instrument alone, however many use its patch.
fn sounds_pool_specs(
  sounds : @sound_bank.Sounds,
) -> ReadOnlyArray[@scheduler.PoolSpec] {
  let sampler = voice_pool_spec(sounds.sampler(), "", key => {
    match key.as_common() {
      Some(common) => common
      None => abort("sampler patch cannot bind instrument-local control")
    }
  })
  let voices = @bank_internal.voices(sounds)
  let instruments = sounds
    .catalog()
    .instruments()
    .iter()
    .map(instrument => {
      let { sound, .. } = instrument
      let number = sound.code()
      voice_pool_spec(voices[sound.slot], sound.name(), key => {
        key.in_bank(number)
      })
    })
  ReadOnlyArray::from_iter(Iter::singleton(sampler) + instruments)
}

///|
/// Why a scheduler cannot play the sound with this number, in the words of a player.
fn sounds_unplayable(
  sounds : @sound_bank.Sounds,
  number : Int32,
  error : @moondsp.VoicePoolError,
) -> SetupError {
  if number == 0 {
    InvalidSampler(error)
  } else {
    InvalidInstrument(sounds.catalog().instruments()[number - 1].sound, error)
  }
}

///|
let default_tempo : @transport.Tempo = @transport.Tempo(@mini.DEFAULT_BPM) catch {
  _ => abort("the default tempo is in range")
}
