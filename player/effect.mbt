///|
/// Where the text of an effect, or a value given to it, is wrong, and why.
#internal(sound_bank)
pub(all) suberror EffectMistake {
  EffectMistake(Int32, String)
}

///|
/// What an effect does to all that stands before it, with the values of one place in a
/// score.
#internal(sound_bank)
struct EffectPatch {
  hums : Bool
  usual : ReadOnlyArray[Double]
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ]
}

///|
/// `build` reads the notes from `PatchBuilder::input`, and each value in the brackets
/// that is not one number from `effect_input`. `usual` is what those are where the score
/// leaves them out. An effect that sounds without notes `hums`.
#internal(sound_bank)
pub fn EffectPatch::EffectPatch(
  hums~ : Bool,
  usual~ : ReadOnlyArray[Double],
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> EffectPatch {
  { hums, usual, build, }
}

///|
/// The control of the value at `index` in the brackets of an effect.
#internal(sound_bank)
pub fn effect_input(index : Int32) -> @moondsp.PatchControl {
  FollowParam(index)
}

///|
/// With those filters after it that the score sets.
fn EffectPatch::patch(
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
type EffectBuilder = (ReadOnlyArray[@sound.EffectValue], Int32) -> EffectPatch raise EffectMistake

///|
/// Add a sound of the text that a score can write after a phrase.
#internal(sound_bank)
pub fn Sounds::add_effect(
  self : Sounds,
  effect : @sound.Effect,
  build : (ReadOnlyArray[@sound.EffectValue], Int32) -> EffectPatch raise EffectMistake,
) -> Sounds {
  {
    ..self,
    catalog: self.catalog.add_effect(effect),
    effects: ReadOnlyArray::from_array([..self.effects, build]),
  }
}

///|
/// Seconds of one ear or one voice. At 48 kHz that is 64 MB.
const MAX_PAST : Double = 348.0

///|
/// How much the sounds of a text remember, each after those before it, or why that is
/// too much.
#internal(sound_bank)
pub fn add_past(
  before : Double,
  name : String,
  seconds : Double,
) -> Result[Double, String] {
  let past = before + seconds
  if past <= MAX_PAST {
    Ok(past)
  } else {
    Err(
      "with '\{name}', the times ago of the text add up to more than \{MAX_PAST} seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears",
    )
  }
}

///|
/// What all its voices remember, in seconds of one.
#internal(sound_bank)
pub fn VoicePatch::past(self : VoicePatch) -> Double {
  self.patch.past() * self.voices.to_double()
}

///|
/// The effects of a score, ready to play. Allocates all that they need.
fn Player::places(
  self : Player,
  proposal : @local.Score,
  sounds : Sounds,
) -> @scheduler.Places raise CompileError {
  let { written, sections, } = @local.places(proposal)
  let names = @local.catalog(proposal).effects()
  let mut past = sounds.past()
  let made = []
  for place in written {
    let { effect, values, at, has_lowpass, has_highpass, .. } = place
    let name = names[effect].name
    let effect = sounds.effects[effect](values, at) catch {
      EffectMistake(at, why) =>
        raise Source(Mistake(at, "in '\{name}': \{why}"))
    }
    let patch = effect.patch(has_lowpass~, has_highpass~) catch {
      error => raise cannot_play(name, at, "\{error}")
    }
    past = match add_past(past, name, patch.past() * 2.0) {
      Ok(past) => past
      Err(why) => raise Source(Mistake(at, why))
    }
    made.push((effect, patch))
  }
  let places = []
  for i, each in made {
    let (effect, patch) = each
    let { effect: number, at, into, section, ways, readers, .. } = written[i]
    let inputs = readers
      .iter()
      .mapi((index, reader) => {
        let usual = effect.usual[index]
        @scheduler.PlaceValue::{ key: effect_input(index), reader, usual, }
      })
      .filter(value => value.reader != 0)
      .collect()
    places.push(
      @scheduler.Place(
        self.context,
        patch,
        hums=effect.hums,
        into~,
        section~,
        ways~,
        inputs~,
      ) catch {
        error => raise cannot_play(names[number].name, at, "\{error}")
      },
    )
  }
  @scheduler.Places(self.context, places, sections)
}

///|
fn cannot_play(name : String, at : Int32, why : String) -> CompileError {
  Source(Mistake(at, "'\{name}' cannot be played: \{why}"))
}
