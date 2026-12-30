///|
/// Where a text is wrong, in UTF-16 code units, and why.
pub(all) suberror Mistake {
  Mistake(Int32, String)
}

///|
/// A text with sounds above its score, ready for a player.
pub struct Document {
  /// The given sounds and those of the text.
  sounds : @sound_bank.Sounds
  /// The text of its sounds.
  above : String
  /// The score, for `sounds.catalog()`. It has spaces where the sounds were
  /// written, so a position in it is the same in the text.
  score : String
}

///|
/// Read the sounds written above the score in `text` and add those that a note
/// can play to `sounds`. The root of each is the value its `pitch` has by itself,
/// or C4. The score itself is not read. A text without sounds is all score.
pub fn read(
  text : String,
  sounds : @sound_bank.Sounds,
) -> Document raise Mistake {
  let { written, parts, effects, score_at, } = playable(text)
  let mut sounds = sounds
  for each in effects {
    let (effect, sound) = each
    sounds = @sound_bank.add_effect(sounds, effect, (values, at) => {
      sound.effect(values, at) catch {
        Mistake(at, why) => raise @sound_bank.EffectMistake(at, why)
      }
    }) catch {
      error => raise Mistake(sound.at, "\{error}")
    }
  }
  for part in parts {
    let (name, at, input) = part
    sounds = @sound_bank.add_part(sounds, name, input~) catch {
      error => raise Mistake(at, "\{error}")
    }
  }
  for each in written {
    let { name, at, root, patch, } = each
    sounds = @sound_bank.add_text_instrument(sounds, name, patch, root?) catch {
      error => raise Mistake(at, "\{error}")
    }
  }
  let above = text[:score_at].to_owned()
  let blank = String::from_array(
    [
      for unit in above.code_units() => if unit == '\n' { '\n' } else { ' ' }
    ],
  )
  { sounds, above, score: blank + text[score_at:].to_owned(), }
}

///|
/// The sounds of a text without a score that a note can play, by name.
pub fn read_instruments(
  text : String,
) -> Map[String, @sound_bank.VoicePatch] raise Mistake {
  let { written, score_at, .. } = playable(text)
  guard text[score_at:].is_blank() else {
    raise Mistake(score_at, "expected a sound")
  }
  Map::from_iter(written.iter().map(each => (each.name, each.patch)))
}

///|
/// A sound that a note can play.
priv struct Playable {
  name : String
  at : Int32
  root : @moondsp.RootPitch?
  patch : @sound_bank.VoicePatch
}

///|
/// The sounds of a text, by what a score can do with them.
priv struct Written {
  /// What a note can play.
  written : Array[Playable]
  /// What neither a note nor a phrase can use, with the input that a note does not give.
  parts : Array[(String, Int32, String)]
  /// What can follow a phrase.
  effects : Array[(@palette.Effect, Sound)]
  score_at : Int32
}

///|
fn playable(text : String) -> Written raise Mistake {
  let reader = Reader(text)
  let budget = Budget::{ steps: 0, }
  let mut past = 0.0
  let written = []
  let parts = []
  let effects = []
  let mut score_at = 0
  while reader.sound() is Some(sound) {
    score_at = reader.at
    let { name, at, .. } = sound
    let root = sound.root()
    let patch = sound.instrument(budget) catch {
      Mistake(_) as mistake => raise mistake
      error => raise Mistake(at, "'\{name}' cannot be played: \{error}")
    }
    match patch {
      Voices(patch) => {
        past = match
          @sound_bank.check_past(past, name, @sound_bank.voice_past(patch)) {
          Ok(past) => past
          Err(why) => raise Mistake(at, why)
        }
        written.push({ name, at, root, patch, })
      }
      Missing(input) =>
        if sound.as_effect() is Some(effect) {
          effects.push((effect, sound))
        } else {
          parts.push((name, at, input))
        }
    }
  }
  reader.score()
  { written, parts, effects, score_at, }
}

///|
/// The pitch it has when a note gives none.
fn Sound::root(self : Sound) -> @moondsp.RootPitch? raise Mistake {
  for input in self.inputs {
    if input is { name: "pitch", usual: Some({ kind, at, }), } {
      guard kind is Number(hertz) && hertz > 0.0 else {
        raise Mistake(at, "a pitch by itself is a number of hertz above 0")
      }
      return Some(@moondsp.RootPitch(@dsp.hz_to_midi(hertz))) catch {
        _ => raise Mistake(at, "nothing can be played at \{hertz} hertz")
      }
    }
  }
  None
}
