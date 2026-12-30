///|
/// The effects of a score, of which all can be played.
fn Player::places(
  self : Player,
  proposal : @local.Score,
  sounds : @sound_bank.Sounds,
) -> @scheduler.PlaceSpecs raise CompileError {
  let { written, sections, } = @local.places(proposal)
  let names = @local.catalog(proposal).effects()
  let mut past = @sound_bank.sounds_past(sounds)
  let places = []
  for place in written {
    let {
      id,
      effect,
      values,
      at,
      into,
      section,
      ways,
      readers,
      has_lowpass,
      has_highpass,
    } = place
    let name = names[effect].name
    let effect = @sound_bank.build_effect(sounds, effect, values, at) catch {
      EffectMistake(at, why) =>
        raise Source(Invalid(Some(at), "in '\{name}': \{why}"))
    }
    let patch = effect.patch(has_lowpass~, has_highpass~) catch {
      error => raise cannot_play(name, at, "\{error}")
    }
    patch.check(self.context) catch {
      error => raise cannot_play(name, at, "\{error}")
    }
    past = match @sound_bank.check_past(past, name, patch.past() * 2.0) {
      Ok(past) => past
      Err(why) => raise Source(Invalid(Some(at), why))
    }
    let usual_values = effect.usual()
    let inputs = readers
      .iter()
      .mapi((index, reader) => {
        let usual = usual_values[index]
        @scheduler.PlaceValue::{
          key: @sound_bank.effect_input(index),
          reader,
          usual,
        }
      })
      // An effect need not use all its inputs.
      .filter(value => value.reader != 0 && patch.control(value.key) is Some(_))
    places.push(@scheduler.PlaceSpec::{
      id,
      patch,
      hums: effect.hums(),
      into,
      section,
      ways,
      inputs: ReadOnlyArray::from_iter(inputs),
    })
  }
  { written: ReadOnlyArray::from_array(places), sections, }
}

///|
fn cannot_play(name : String, at : Int32, why : String) -> CompileError {
  Source(Invalid(Some(at), "'\{name}' cannot be played: \{why}"))
}
