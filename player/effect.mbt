///|
/// The effects of a score, of which all can be played.
fn Player::effects(
  self : Player,
  proposal : @local.Score,
  sounds : @sound_bank.Sounds,
) -> @scheduler.PlayableEffects raise CompileError {
  let { written, sections, } = @local.effects(proposal)
  let names = @local.catalog(proposal).effects()
  let mut past = @sound_bank.sounds_past(sounds)
  let playable = []
  for each in written {
    let {
      id,
      effect,
      values,
      at,
      plays_into,
      section,
      marks,
      readers,
      has_lowpass,
      has_highpass,
    } = each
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
        let key = @sound_bank.effect_input(index)
        // An effect need not use all its inputs.
        guard reader is Some(reader) && patch.control(key) is Some(_) else {
          return None
        }
        Some(@scheduler.ChangingInput::{
          key,
          reader,
          usual: usual_values[index],
        })
      })
      .filter_map(input => input)
    playable.push(@scheduler.PlayableEffect::{
      id,
      patch,
      sounds_by_itself: effect.sounds_by_itself(),
      plays_into,
      section,
      marks,
      inputs: ReadOnlyArray::from_iter(inputs),
    })
  }
  { written: ReadOnlyArray::from_array(playable), sections, }
}

///|
fn cannot_play(name : String, at : Int32, why : String) -> CompileError {
  Source(Invalid(Some(at), "'\{name}' cannot be played: \{why}"))
}
