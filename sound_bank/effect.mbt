///|
/// Where the text of an effect, or a value given to it, is wrong, and why.
#internal(sound_bank)
pub(all) suberror EffectMistake {
  EffectMistake(Int32, String)
}

///|
/// What an effect does to all that stands before it, with the values of one written effect.
#internal(sound_bank)
struct EffectPatch {
  sounds_by_itself : Bool
  usual : ReadOnlyArray[Double]
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ]
}

///|
/// `build` reads the notes from `PatchBuilder::input`, and each value in the brackets
/// that is not one number from `effect_input`. `usual` is what those are where the score
/// leaves them out.
#internal(sound_bank)
pub fn EffectPatch::EffectPatch(
  sounds_by_itself~ : Bool,
  usual~ : ReadOnlyArray[Double],
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> EffectPatch {
  { sounds_by_itself, usual, build, }
}

///|
#internal(sound_bank)
pub fn EffectPatch::sounds_by_itself(self : EffectPatch) -> Bool {
  self.sounds_by_itself
}

///|
#internal(sound_bank)
pub fn EffectPatch::usual(self : EffectPatch) -> ReadOnlyArray[Double] {
  self.usual
}

///|
/// The control of the value at `index` in the brackets of an effect.
#internal(sound_bank)
pub fn effect_input(index : Int32) -> @moondsp.PatchControl {
  FollowParam(index)
}

///|
/// With those filters after it that the score sets.
#internal(sound_bank)
pub fn EffectPatch::patch(
  self : EffectPatch,
  has_lowpass~ : Bool,
  has_highpass~ : Bool,
) -> @moondsp.Patch[@moondsp.PatchControl] raise @moondsp.PatchError {
  @moondsp.Patch::build(patch => {
    let output = (self.build)(patch)
    let low = if has_lowpass { score_lowpass(patch, output) } else { output }
    if has_highpass {
      score_highpass(patch, low)
    } else {
      low
    }
  })
}

///|
/// Makes an effect for the values in its brackets and for the position of its name.
type EffectBuilder = (ReadOnlyArray[@palette.EffectValue], Int32) -> EffectPatch raise EffectMistake

///|
/// Add a sound of the text that a score can write after a phrase.
#internal(sound_bank)
pub fn add_effect(
  sounds : Sounds,
  effect : @palette.Effect,
  build : (ReadOnlyArray[@palette.EffectValue], Int32) -> EffectPatch raise EffectMistake,
) -> Sounds raise @palette.SoundNameError {
  {
    ..sounds,
    catalog: sounds.catalog.add_effect(effect),
    effects: ReadOnlyArray::from_array([..sounds.effects, build]),
  }
}

///|
/// Build the `index`-th registered effect for the given score values and position.
#internal(sound_bank)
pub fn build_effect(
  sounds : Sounds,
  index : Int32,
  values : ReadOnlyArray[@palette.EffectValue],
  at : Int32,
) -> EffectPatch raise EffectMistake {
  sounds.effects[index](values, at)
}

///|
/// How much the sounds of a text remember, each after those before it, or why
/// that exceeds `@graph.MAX_PAST` seconds.
#internal(sound_bank)
pub fn check_past(
  before : Double,
  name : String,
  seconds : Double,
) -> Result[Double, String] {
  let past = before + seconds
  if past <= @graph.MAX_PAST {
    Ok(past)
  } else {
    Err(
      "with '\{name}', the times ago of the text add up to more than \{@graph.MAX_PAST} seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room",
    )
  }
}
