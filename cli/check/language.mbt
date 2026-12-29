///|
/// How the call is written: `?` marks what may be left out, and `…` more of the
/// same.
fn form(call : @mini.Call) -> String {
  let slot = (argument : @mini.Argument) => {
    match argument.kind {
      Sounds | Text => "\"\{argument.name}\""
      _ => argument.name
    }
  }
  let slots = [
    ..call.required.map(slot),
    ..call.optional.map(argument => "\{slot(argument)}?"),
    ..call.repeated.iter().map(_ => "…"),
  ]
  let written = "\{call.name}(\{slots.join(", ")})"
  match call.position {
    AfterSong | AfterPattern | AfterSignal => ".\{written}"
    Declaration => "\{written};"
    Arrangement | Pattern | SongItem | Callback => written
  }
}

///|
/// Names on the left and what they mean on the right.
fn entries(rows : Array[(String, String)]) -> Array[String] {
  let width = rows
    .iter()
    .map(row => row.0.length())
    .fold(init=0, (a, b) => if a > b { a } else { b })
  rows.map(row => "  \{row.0.pad_end(width, ' ')}  \{row.1}")
}

///|
/// Everything that a score can say, besides the names of sounds and the sounds
/// that it defines.
pub fn language_lines() -> Array[String] {
  let { calls, signals, .. } = @mini.vocabulary()
  let at = (is_there : (@mini.Position) -> Bool) => {
    entries(
      [
        for call in calls if is_there(call.position) => {
          (form(call), call.description)
        }
      ],
    )
  }
  let terms = (terms : Array[@mini.Term]) => {
    entries(terms.map(term => (term.name, term.description)))
  }
  [
    "Patterns. a + b plays both, and let name = a; gives one a name for later:",
    ..at(position => position is Pattern),
    "",
    "Inside the quotes, with any names in place of these:",
    ..terms(@mini.notation_marks()),
    "",
    "Methods, as in s(\"bd\").gain(0.5):",
    "  A value is a number, numbers in quotes such as \"0.2 0.8\", or a signal such as sine.",
    "  f is one or more methods without the first dot, as in fast(2).gain(0.5).",
    ..at(position => position is AfterPattern),
    "",
    "Signals, as in .gain(sine.range(0.2, 0.8).slow(4)):",
    ..terms(signals),
    ..at(position => position is AfterSignal),
    "",
    "Before the pattern or the song:",
    ..at(position => position is Declaration),
    "",
    "Songs, in place of a pattern:",
    ..at(position => position is (Arrangement | SongItem | AfterSong)),
  ]
}
