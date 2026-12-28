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
  patch : @moondsp.Patch[@moondsp.PatchControl]
  hums : Bool
}

///|
/// `build` reads the notes from `PatchBuilder::input`. An effect that sounds without
/// them `hums`.
#internal(sound_bank)
pub fn EffectPatch::EffectPatch(
  hums~ : Bool,
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> EffectPatch raise @moondsp.PatchError {
  { patch: @moondsp.Patch::build(build), hums, }
}

///|
/// Makes an effect for the values in the brackets, each with where it is written, and
/// for the position of its name.
type EffectBuilder = (ReadOnlyArray[(Double, Int32)], Int32) -> EffectPatch raise EffectMistake

///|
/// Add a sound of the text that a score can write after a phrase.
#internal(sound_bank)
pub fn Sounds::add_effect(
  self : Sounds,
  effect : @sound.Effect,
  build : (ReadOnlyArray[(Double, Int32)], Int32) -> EffectPatch raise EffectMistake,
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
) -> @scheduler.Places raise CompileError {
  let { written, sections, } = @local.places(proposal)
  let names = @local.catalog(proposal).effects()
  let mut past = self.past
  let patches = []
  for place in written {
    let { effect, values, at, .. } = place
    let patch = self.effects[effect](values, at) catch {
      EffectMistake(at, why) =>
        raise Source(Mistake(at, "in '\{names[effect].name}': \{why}"))
    }
    past = match add_past(past, names[effect].name, patch.patch.past() * 2.0) {
      Ok(past) => past
      Err(why) => raise Source(Mistake(at, why))
    }
    patches.push(patch)
  }
  let places = []
  for i, patch in patches {
    let { effect, at, into, section, .. } = written[i]
    places.push(
      @scheduler.Place(
        self.context,
        patch.patch,
        hums=patch.hums,
        into~,
        section~,
      ) catch {
        error =>
          raise Source(
            Mistake(at, "'\{names[effect].name}' cannot be played: \{error}"),
          )
      },
    )
  }
  @scheduler.Places(self.context, places, sections)
}
