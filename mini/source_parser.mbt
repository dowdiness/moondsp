///|
/// The source accepted by the player, after pattern bindings and declarations
/// have been separated from the playable body. Nothing is lowered yet, so
/// admission can cost every document first.
priv enum PlayBody {
  Pattern(ScoreDoc)
  /// The song, its sections still documents, and whether it repeats.
  Arrangement(@song.Song[ScoreDoc], Bool)
}

///|
/// Tempo of a source that declares no `bpm(...)`.
pub const DEFAULT_BPM : Double = 120.0

///|
priv struct PlaySource {
  body : PlayBody
  bpm : Double
  outline : Array[PartOutline]
  declarations : Array[LetDeclaration]
  warnings : Array[SourceWarning]
}

///|
fn PlaySource::body(self : PlaySource) -> PlayBody {
  self.body
}

///|
fn PlaySource::bpm(self : PlaySource) -> Double {
  self.bpm
}

///|
/// The tempo of the `bpm(` statement written at `start`, read from after its
/// `(` through its `;`.
fn Parser::parse_bpm_statement(
  self : Parser,
  start : Int32,
) -> Double raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let value = self.read_number()
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  self.skip_whitespace()
  self.expect_char(';')
  guard value > 0.0 else {
    raise Mistake(start, "bpm() requires a positive number, got \{value}")
  }
  value
}

///|
/// Parse one player source with its source map. Bindings use the existing
/// mini parser and are resolved before dispatching the body by its leading
/// token (`song(` versus an ordinary pattern expression); no parser fallback
/// is used.
///
/// A top-level `bpm(number);` is optional. A song may also contain its
/// historical `bpm(number)` item, but declaring both is rejected.
/// What a player can afford is decided afterwards, by `PlaySource::admit`.
fn parse_tracked_source(
  input : String,
  origins : SourceMap,
) -> PlaySource raise SourceProblem {
  guard !input.is_empty() else { raise Mistake(0, "empty input") }
  guard input.length() <= DRAFT_SOURCE_LIMIT else { raise OverLimit(Length) }
  let parser = Parser(input)
  let builder = MiniDocBuilder(origins=Some(origins))
  // A top-level `bpm(...)` and where it was written.
  let mut authored_bpm : (Int32, Double)? = None
  // Where `song(` opens the body, when it does.
  let song_at : Int32? = while true {
    parser.parse_bindings(builder)
    parser.skip_whitespace()
    let at = parser.pos
    match parser.read_call(Declaration::parse) {
      Some(Bpm) => {
        guard authored_bpm is None else {
          raise Mistake(at, "duplicate bpm(...)")
        }
        authored_bpm = Some((at, parser.parse_bpm_statement(at)))
      }
      None =>
        break match parser.read_call(Arrangement::parse) {
          Some(Song) => Some(at)
          None => None
        }
    }
  } nobreak {
    None
  }
  let body_at = parser.pos
  if song_at is Some(song_at) {
    let (parsed, repeating, bpm) = parser.parse_play_song(
      song_at, builder, authored_bpm,
    )
    {
      body: Arrangement(parsed.song, repeating),
      bpm,
      outline: parsed.outline,
      declarations: parser.declarations,
      warnings: parser.warnings,
    }
  } else {
    guard !parser.at_end() else { raise Mistake(body_at, "empty input") }
    let doc = match mini_collect_dollar_blocks(input, start=parser.pos) {
      Some(blocks) =>
        parse_doc_dollar_stack_program(input, parser, builder, blocks)
      None => {
        let doc = parser.parse_doc_expr(builder)
        parser.skip_whitespace()
        guard parser.at_end() else {
          raise Mistake(
            parser.pos,
            "unexpected trailing input '\{input[parser.pos:].to_owned()}'",
          )
        }
        doc
      }
    }
    {
      body: Pattern(doc),
      bpm: authored_bpm.map(declared => declared.1).unwrap_or(DEFAULT_BPM),
      outline: [],
      declarations: parser.declarations,
      warnings: parser.warnings,
    }
  }
}

///|
/// Parse the `song(` body opened at `song_at`, from after its `(`, and its
/// optional `.repeat()`, returning the song, whether it repeats, and its tempo.
fn Parser::parse_play_song(
  self : Parser,
  song_at : Int32,
  builder : MiniDocBuilder,
  authored_bpm : (Int32, Double)?,
) -> (ParsedSong[ScoreDoc], Bool, Double) raise SourceProblem {
  let parsed = self.parse_song_body(song_at, builder)
  self.skip_whitespace()
  let before_method = self.pos
  let repeating = if !self.at_end() && self.input[self.pos] == '.' {
    self.pos += 1
    match self.read_call(ArrangementMethod::parse) {
      Some(Repeat) => {
        let open_at = self.pos - 1
        self.expect_close_paren(open_at)
        true
      }
      None => {
        let method_at = self.pos
        let name = self.read_ident()
        if method_hint(
            name,
            ArrangementMethod::all().map(ArrangementMethod::name),
          )
          is Some(hint) {
          raise Mistake(method_at, "unknown song method '\{name}'; \{hint}")
        }
        self.pos = before_method
        false
      }
    }
  } else {
    false
  }
  self.skip_whitespace()
  guard self.at_end() else {
    raise Mistake(
      self.pos,
      "unexpected trailing input '\{self.input[self.pos:].to_owned()}'",
    )
  }
  if authored_bpm is Some((at, _)) && parsed.bpm() is Some(_) {
    raise Mistake(at, "duplicate bpm(...)")
  }
  let bpm = match authored_bpm {
    Some((_, value)) => value
    None => parsed.bpm().unwrap_or(DEFAULT_BPM)
  }
  (parsed, repeating, bpm)
}
