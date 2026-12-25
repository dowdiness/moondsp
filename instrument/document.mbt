///|
/// A text with instruments above its score, ready for a player.
pub struct Document {
  /// The given sounds and, after them, the instruments of the text.
  sounds : @player.Sounds
  /// The score, for `sounds.catalog()`. It has spaces where the instruments
  /// were, so a place in it is the same place in the text.
  score : String
}

///|
/// Read the instruments written above the score in `text` and add them to
/// `sounds`. The score itself is not read. A text without instruments is all
/// score.
pub fn read(
  text : String,
  sounds : @player.Sounds,
) -> Document raise @mini.SourceProblem {
  let reader = Reader::{ text, at: 0, nesting: 0, }
  let processes : Processes = Map([])
  let mut sounds = sounds
  let mut score_at = 0
  while reader.definition() is Some({ name, at, body, }) {
    score_at = reader.at
    match body {
      Process(params, body) => {
        guard !processes.contains(name) else {
          raise Mistake(at, "'\{name}' is already defined")
        }
        processes[name] = { params, body, above: processes.copy(), }
      }
      Instrument(body) => {
        let patch = body.sound(processes).to_patch() catch {
            @mini.SourceProblem::Mistake(_) as mistake => raise mistake
            error => raise Mistake(at, "'\{name}' cannot be played: \{error}")
          }
        sounds = sounds.add_instrument(name, patch) catch {
          InvalidInstrumentName(error) => raise Mistake(at, "\{error}")
          error => raise Mistake(at, "\{error}")
        }
      }
    }
  }
  let blank = String::from_array(
    [
      for c in text[:score_at] => if c == '\n' { c } else { ' ' }
    ],
  )
  { sounds, score: blank + text[score_at:].to_owned(), }
}
