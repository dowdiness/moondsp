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
pub struct EffectPatch {
  priv patch : @moondsp.Patch[@moondsp.PatchControl]
  priv hums : Bool
  priv past : Double
}

///|
/// `build` reads the notes from `PatchBuilder::input`. An effect that sounds without
/// them `hums`. `past` is how many seconds it remembers.
#internal(sound_bank)
pub fn EffectPatch::EffectPatch(
  hums~ : Bool,
  past~ : Double,
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> EffectPatch raise @moondsp.PatchError {
  { patch: @moondsp.Patch::build(build), hums, past, }
}

///|
/// Makes an effect for the values in the brackets, each with where it is written, and
/// for the place of its name.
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
/// This remembers `seconds` of the past in each voice.
#internal(sound_bank)
pub fn VoicePatch::with_past(self : VoicePatch, seconds : Double) -> VoicePatch {
  { ..self, past: seconds, }
}

///|
/// What a text can remember, in seconds of one ear or one voice. At 48 kHz that is 64
/// MB.
const MAX_PAST : Double = 348.0

///|
fn Sounds::past(self : Sounds) -> Double {
  let mut seconds = 0.0
  for i, instrument in self.catalog.instruments() {
    if instrument.is_of_text {
      seconds += self.voices[i].past * self.voices[i].voices.to_double()
    }
  }
  seconds
}

///|
/// The effects of a score, ready to play. Allocates all that they need.
fn Player::places(
  self : Player,
  proposal : @local.Score,
) -> @scheduler.Places? raise CompileError {
  let { written, sections, } = @local.places(proposal)
  guard !written.is_empty() else { return None }
  let names = @local.catalog(proposal).effects()
  let mut past = self.past
  let patches = []
  for place in written {
    let { effect, values, at, .. } = place
    let patch = self.effects[effect](values, at) catch {
      EffectMistake(at, why) =>
        raise Source(Mistake(at, "in '\{names[effect].name}': \{why}"))
    }
    past += patch.past * 2.0
    guard past <= MAX_PAST else {
      raise Source(
        Mistake(
          at,
          "the times ago of the text add up to more than \{MAX_PAST} seconds; those of '\{names[effect].name}' count twice, for two ears, and those of a note once for each of its voices",
        ),
      )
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
  Some(@scheduler.Places(self.context, places, sections))
}
