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
    position if position.follows_dot() => ".\{written}"
    Declaration => "\{written};"
    _ => written
  }
}

///|
/// Pad every cell to its column, to the left of it for those in `left`.
pub fn table(
  rows : Array[Array[String]],
  left~ : Array[Int32],
) -> Array[String] {
  let widths = Array::makei(rows[0].length(), i => {
    rows.iter().map(row => row[i].length()).fold(init=0, (a, b) => a.max(b))
  })
  rows.map(row => {
    row
    .mapi((i, cell) => {
      if left.contains(i) {
        cell.pad_end(widths[i], ' ')
      } else {
        cell.pad_start(widths[i], ' ')
      }
    })
    .join("  ")
    .trim_end()
    .to_owned()
  })
}

///|
/// Names on the left and what is said of them on the right.
pub fn entries(rows : Array[Array[String]]) -> Array[String] {
  table(rows, left=Array::makei(rows[0].length(), i => i)).map(row => "  \{row}")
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
          [form(call), call.description]
        }
      ],
    )
  }
  let terms = (terms : Array[@mini.Term]) => {
    entries(terms.map(term => [term.name, term.description]))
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
