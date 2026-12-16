///|
/// Play each note on the instrument `instruments` has at its onset.
fn NoteExpr::on(
  self : NoteExpr,
  builder : MiniDocBuilder,
  instruments : @pattern.PatternDoc[VoiceName],
) -> ScoreDoc raise SourceProblem {
  let doc = builder.expression_docs[self.0.0]
  let id = builder.node_id("instruments", [doc.root(), instruments.root()], "")
  @pattern.PatternDoc::merge_values(
    id~,
    left=doc,
    right=instruments,
    apply=played_on,
  ) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
/// `event` played on `voice`: an instrument, or a sample at the note's pitch.
fn played_on(event : @score.ScoreEvent, voice : VoiceName) -> @score.ScoreEvent {
  match event.sound {
    Note(_, pitch~) | Play(_, pitch~) =>
      match voice {
        Instrument(instrument) => { ..event, sound: Note(instrument, pitch~), }
        Sample(sample) => { ..event, sound: Play(sample, pitch~), }
      }
    // Unreachable: a `NoteExpr` holds no hits. Pattern queries run on the
    // audio thread, so the event stays as it is instead of aborting. A
    // payload that rules out hits is rejected in ADR-0022.
    Hit(_) => event
  }
}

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
    parser.parse_bindings()
    parser.skip_whitespace()
    let at = parser.pos
    match parser.read_call(Arrangement::parse) {
      Some(Song) => {
        let (_, repeating, _) = parser.parse_play_song(at, None)
        if repeating {
          []
        } else {
          ArrangementMethod::all().map(ArrangementMethod::call)
        }
      }
      None => {
        let value = parser.resolve_value(parser.parse_syntax_expr())
        parser.expect_end()
        Method::all()
        .filter(candidate => candidate.follows(value, parser))
        .map(Method::call)
      }
    }
  })() catch {
    _ => []
  }
}

///|
/// Whether the method may follow `score`, by the rules the compiler applies.
fn Method::follows(
  self : Method,
  value : AuthoringValue,
  parser : Parser,
) -> Bool {
  match self {
    Instrument =>
      match value {
        Harmony(_) => true
        Compiled(id) => !parser.expressions[id.0].has_hits
      }
    Chord(op) =>
      match value {
        Harmony(prog) => !prog.config.has(op)
        Compiled(_) => false
      }
    Transform(_) => true
  }
}
