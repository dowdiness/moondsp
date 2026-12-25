///|
/// Where a text is wrong, in UTF-16 code units, and why.
pub(all) suberror Mistake {
  Mistake(Int32, String)
}

///|
/// A text with instruments above its score, ready for a player.
pub struct Document {
  /// The given sounds and the instruments of the text.
  sounds : @player.Sounds
  /// The score, for `sounds.catalog()`. It has spaces where the instruments
  /// were, so a place in it is the same place in the text.
  score : String
}

///|
/// Read the instruments written above the score in `text` and add them to
/// `sounds`, each with C4 as its root. One with the name of an instrument in
/// `sounds` takes its place, so that it plays the same whether or not `sounds` has
/// one. The score itself is not read. A text without instruments is all score.
pub fn read(text : String, sounds : @player.Sounds) -> Document raise Mistake {
  let (written, score_at) = instruments(text)
  let given = sounds.catalog()
  let mut sounds = sounds
  for name, instrument in written {
    let (patch, at) = instrument
    sounds = try {
      if given.find(name) is Some(sound) && sound.kind is Instrument {
        sounds.replace_instrument(sound, patch, root=RootPitch(60.0))
      } else {
        sounds.add_instrument(name, patch)
      }
    } catch {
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
/// The instruments of a text without a score, by name.
pub fn read_instruments(
  text : String,
) -> Map[String, @player.VoicePatch] raise Mistake {
  let (written, score_at) = instruments(text)
  guard text[score_at:].is_blank() else {
    raise Mistake(score_at, "expected an instrument")
  }
  written.map((_, instrument) => instrument.0)
}

///|
/// Each instrument with the place of its name, and where the score starts.
fn instruments(
  text : String,
) -> (Map[String, (@player.VoicePatch, Int32)], Int32) raise Mistake {
  let reader = Reader(text)
  let budget = Budget::{ steps: 0, }
  let written = Map([])
  let mut score_at = 0
  while reader.instrument() is Some((name, at, body)) {
    score_at = reader.at
    guard !written.contains(name) else {
      raise Mistake(at, "'\{name}' is already defined")
    }
    let patch = body.instrument(budget) catch {
      Mistake(_) as mistake => raise mistake
      error => raise Mistake(at, "'\{name}' cannot be played: \{error}")
    }
    written[name] = (patch, at)
  }
  (written, score_at)
}
