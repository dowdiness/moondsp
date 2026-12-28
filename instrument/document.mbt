///|
/// Where a text is wrong, in UTF-16 code units, and why.
pub(all) suberror Mistake {
  Mistake(Int32, String)
}

///|
/// A text with sounds above its score, ready for a player.
pub struct Document {
  /// The given sounds and those of the text.
  sounds : @player.Sounds
  /// The score, for `sounds.catalog()`. It has spaces where the sounds were
  /// written, so a place in it is the same place in the text.
  score : String
}

///|
/// Read the sounds written above the score in `text` and add those that a note
/// can play to `sounds`. The root of each is the value its `pitch` has by itself,
/// or C4. The score itself is not read. A text without sounds is all score.
pub fn read(text : String, sounds : @player.Sounds) -> Document raise Mistake {
  let (written, parts, score_at) = playable(text)
  let mut sounds = sounds
  for part in parts {
    let (name, input) = part
    sounds = sounds.add_part(name, input~)
  }
  for each in written {
    let { name, at, root, patch, } = each
    sounds = sounds.add_instrument(name, patch, root?, is_of_text=true) catch {
      error => raise Mistake(at, "\{error}")
    }
  }
  let blank = String::from_array(
    [
      for unit in text[:score_at].code_units() => {
        if unit == '\n' {
          '\n'
        } else {
          ' '
        }
      }
    ],
  )
  { sounds, score: blank + text[score_at:].to_owned(), }
}

///|
/// The sounds of a text without a score that a note can play, by name.
pub fn read_instruments(
  text : String,
) -> Map[String, @player.VoicePatch] raise Mistake {
  let (written, _, score_at) = playable(text)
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
  patch : @player.VoicePatch
}

///|
/// The sounds that a note can play, each other one with the input that a note
/// does not give, and where the score starts.
fn playable(
  text : String,
) -> (Array[Playable], Array[(String, String)], Int32) raise Mistake {
  let reader = Reader(text)
  let budget = Budget::{ steps: 0, past: 0.0, }
  let written = []
  let parts = []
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
      Voices(patch) => written.push({ name, at, root, patch, })
      Missing(input) => parts.push((name, input))
    }
  }
  (written, parts, score_at)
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
