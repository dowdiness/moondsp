///|
/// The methods that may follow `receiver`, a pattern or `song(…)` after the
/// `let` bindings it uses. Code that does not compile takes none. A signal's
/// methods do not depend on the signal, so they are its position's calls.
pub fn methods_after(
  receiver : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Array[Call] {
  let parser = Parser(receiver, catalog~)
  (fn() raise SourceProblem {
    let header = parser.parse_header()
    match header.song_at {
      Some(at) => {
        let parsed = parser.parse_song_body(at, header.bpm)
        if parsed.repeat_at is Some(_) {
          []
        } else {
          calls_for(ArrangementMethod::all(), AfterSong)
        }
      }
      None => {
        let value = parser.resolve_value(parser.parse_syntax_expr())
        parser.expect_end()
        calls_for(
          Method::all().filter(candidate => candidate.follows(value)),
          AfterPattern,
        )
      }
    }
  })() catch {
    _ => []
  }
}

///|
/// Whether the method may follow `score`, by the rules the compiler applies.
fn Method::follows(self : Method, value : AuthoringValue) -> Bool {
  match self {
    Transform(_) | Instrument => true
    Chord(op) =>
      match value {
        Harmony(prog) => !prog.config.has(op)
        Compiled(_) => false
      }
  }
}
