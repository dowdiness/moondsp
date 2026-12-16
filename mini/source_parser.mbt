///|
/// The same layout refers to indexed roots during resolution and documents
/// during query costing.
priv enum PlayBody[A] {
  Pattern(A)
  Arrangement(@song.Song[A], Bool)
}

///|
priv struct ResolvedScore {
  expressions : Array[ResolvedMiniExpr]
  body : PlayBody[ExprId]
  body_at : Int32
  construction : Construction
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  outline : Array[PartOutline]
  solo_sources : SoloSources?
  warnings : Array[SourceWarning]
}

///|
/// Tempo of a source that declares no `bpm(...)`.
pub const DEFAULT_BPM : Double = 120.0

///|
/// Default shared stereo delay settings when a score declares no `delay(...)`.
pub const DEFAULT_DELAY_LEFT_BEATS : Double = 0.75

///|
pub const DEFAULT_DELAY_RIGHT_BEATS : Double = 1.0

///|
pub const DEFAULT_DELAY_FEEDBACK : Double = 0.42

///|
pub const DEFAULT_DELAY_DAMPING : Double = 0.35

///|
/// Shared tempo-synced stereo delay bus configuration for a score.
#derive(Eq, Debug)
pub struct DelayConfig {
  priv left_beats : Double
  priv right_beats : Double
  priv feedback : Double
  priv damping : Double
}

///|
pub fn DelayConfig::default() -> DelayConfig {
  {
    left_beats: DEFAULT_DELAY_LEFT_BEATS,
    right_beats: DEFAULT_DELAY_RIGHT_BEATS,
    feedback: DEFAULT_DELAY_FEEDBACK,
    damping: DEFAULT_DELAY_DAMPING,
  }
}

///|
pub fn DelayConfig::left_beats(self : DelayConfig) -> Double {
  self.left_beats
}

///|
pub fn DelayConfig::right_beats(self : DelayConfig) -> Double {
  self.right_beats
}

///|
pub fn DelayConfig::feedback(self : DelayConfig) -> Double {
  self.feedback
}

///|
pub fn DelayConfig::damping(self : DelayConfig) -> Double {
  self.damping
}

///|
/// Default master bus soft-clipper drive when a score declares no `master(...)`.
pub const DEFAULT_MASTER_DRIVE : Double = 0.0

///|
/// Default master bus compressor amount when a score declares no `master(...)`.
pub const DEFAULT_MASTER_COMPRESSION : Double = 0.0

///|
/// Master bus dynamics configuration for a score (`drive` and `compression` in `0..1`).
/// The default (`0.0, 0.0`) is transparent and leaves dry + wet output untouched.
#derive(Eq, Debug)
pub struct MasterConfig {
  priv drive : Double
  priv compression : Double
}

///|
pub fn MasterConfig::default() -> MasterConfig {
  { drive: DEFAULT_MASTER_DRIVE, compression: DEFAULT_MASTER_COMPRESSION, }
}

///|
pub fn MasterConfig::drive(self : MasterConfig) -> Double {
  self.drive
}

///|
pub fn MasterConfig::compression(self : MasterConfig) -> Double {
  self.compression
}

///|
pub fn MasterConfig::is_transparent(self : MasterConfig) -> Bool {
  self.drive == 0.0 && self.compression == 0.0
}

///|
priv struct PlaySource {
  catalog : @sound.Catalog
  body : PlayBody[ScoreDoc]
  construction : Construction
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  outline : Array[PartOutline]
  solo_sources : SoloSources?
  warnings : Array[SourceWarning]
  layers : LayerIndex
}

///|
fn PlaySource::body(self : PlaySource) -> PlayBody[ScoreDoc] {
  self.body
}

///|
fn PlaySource::bpm(self : PlaySource) -> Double {
  self.bpm
}

///|
fn PlaySource::delay(self : PlaySource) -> DelayConfig {
  self.delay
}

///|
fn PlaySource::master(self : PlaySource) -> MasterConfig {
  self.master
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
/// The `delay(left_beats[, right_beats[, feedback[, damping]]])` arguments
/// written at `start`, read from after `(` through `)`.
fn Parser::parse_delay_args(
  self : Parser,
  start : Int32,
) -> DelayConfig raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let left_beats = self.read_number()
  self.skip_whitespace()
  let mut right_beats = left_beats
  let mut feedback = DEFAULT_DELAY_FEEDBACK
  let mut damping = DEFAULT_DELAY_DAMPING
  if !self.at_end() && self.input[self.pos] == ',' {
    self.pos += 1
    self.skip_whitespace()
    right_beats = self.read_number()
    self.skip_whitespace()
    if !self.at_end() && self.input[self.pos] == ',' {
      self.pos += 1
      self.skip_whitespace()
      feedback = self.read_number()
      self.skip_whitespace()
      if !self.at_end() && self.input[self.pos] == ',' {
        self.pos += 1
        self.skip_whitespace()
        damping = self.read_number()
        self.skip_whitespace()
      }
    }
  }
  self.expect_close_paren(open_at)
  guard left_beats > 0.0 && !left_beats.is_inf() else {
    raise Mistake(
      start,
      "delay() requires a finite positive left_beats, got \{left_beats}",
    )
  }
  guard right_beats > 0.0 && !right_beats.is_inf() else {
    raise Mistake(
      start,
      "delay() requires a finite positive right_beats, got \{right_beats}",
    )
  }
  guard feedback >= 0.0 && feedback <= 0.95 else {
    raise Mistake(
      start,
      "delay() requires feedback between 0 and 0.95, got \{feedback}",
    )
  }
  guard damping >= 0.0 && damping <= 0.95 else {
    raise Mistake(
      start,
      "delay() requires damping between 0 and 0.95, got \{damping}",
    )
  }
  { left_beats, right_beats, feedback, damping, }
}

///|
/// The shared delay bus configuration of the `delay(` statement written at
/// `start`, read from after its `(` through its `;`.
fn Parser::parse_delay_statement(
  self : Parser,
  start : Int32,
) -> DelayConfig raise SourceProblem {
  let config = self.parse_delay_args(start)
  self.skip_whitespace()
  self.expect_char(';')
  config
}

///|
/// The `master(drive[, compression])` arguments written at `start`, read from after
/// `(` through `)`.
fn Parser::parse_master_args(
  self : Parser,
  start : Int32,
) -> MasterConfig raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let drive = self.read_number()
  self.skip_whitespace()
  let mut compression = DEFAULT_MASTER_COMPRESSION
  if !self.at_end() && self.input[self.pos] == ',' {
    self.pos += 1
    self.skip_whitespace()
    compression = self.read_number()
    self.skip_whitespace()
  }
  self.expect_close_paren(open_at)
  guard drive >= 0.0 && drive <= 1.0 else {
    raise Mistake(
      start,
      "master() requires drive between 0 and 1, got \{drive}",
    )
  }
  guard compression >= 0.0 && compression <= 1.0 else {
    raise Mistake(
      start,
      "master() requires compression between 0 and 1, got \{compression}",
    )
  }
  { drive, compression, }
}

///|
/// The master bus dynamics configuration of the `master(` statement written at
/// `start`, read from after its `(` through its `;`.
fn Parser::parse_master_statement(
  self : Parser,
  start : Int32,
) -> MasterConfig raise SourceProblem {
  let config = self.parse_master_args(start)
  self.skip_whitespace()
  self.expect_char(';')
  config
}

///|
/// Parse one source, optionally tracking its source origins. Bindings use the existing
/// mini parser and are resolved before dispatching the body by its leading
/// token (`song(` versus an ordinary pattern expression); no parser fallback
/// is used.
///
/// A top-level `bpm(number);` is optional. A song may also contain its
/// historical `bpm(number)` item, but declaring both is rejected.
/// What a player can afford is decided afterwards, by `PlaySource::admit`.
fn parse_source(
  input : String,
  origins? : SourceMap,
  catalog~ : @sound.Catalog,
) -> PlaySource raise SourceProblem {
  let score = resolve_score(input, origins?, catalog~)
  let builder = MiniDocBuilder::with_origins(
    origins.map(map => map.resolve_origins(score.expressions)),
  )
  builder.build_expressions(score.expressions, score.body)
  let body : PlayBody[ScoreDoc] = match score.body {
    Pattern(root) => Pattern(builder.expression_docs[root.0])
    Arrangement(song, repeat) =>
      Arrangement(song.map(id => builder.expression_docs[id.0]), repeat)
  }
  {
    catalog,
    body,
    construction: score.construction,
    bpm: score.bpm,
    delay: score.delay,
    master: score.master,
    outline: score.outline,
    solo_sources: score.solo_sources,
    warnings: score.warnings,
    layers: builder.layers,
  }
}

///|
fn resolve_score(
  input : String,
  origins? : SourceMap,
  catalog~ : @sound.Catalog,
) -> ResolvedScore raise SourceProblem {
  guard !input.is_empty() else { raise Mistake(0, "empty input") }
  guard input.length() <= DRAFT_SOURCE_LIMIT else { raise OverLimit(Length) }
  let solo_sources = match origins {
    Some(map) if !map.definitions.is_empty() =>
      Some({
        definitions: map.definitions,
        dependencies: Map([]),
        scopes: Map([]),
      })
    _ => None
  }
  let parser = Parser(input, solo_sources?, catalog~)
  // Top-level `bpm(...)`, `delay(...)`, and `master(...)` declarations.
  let mut authored_bpm : (Int32, Double)? = None
  let mut authored_delay : (Int32, DelayConfig)? = None
  let mut authored_master : (Int32, MasterConfig)? = None
  // Where `song(` opens the body, when it does.
  let song_at : Int32? = while true {
    parser.parse_bindings()
    parser.skip_whitespace()
    let at = parser.pos
    match parser.read_call(Declaration::parse) {
      Some(Bpm) => {
        guard authored_bpm is None else {
          raise Mistake(at, "duplicate bpm(...)")
        }
        authored_bpm = Some((at, parser.parse_bpm_statement(at)))
      }
      Some(Delay) => {
        guard authored_delay is None else {
          raise Mistake(at, "duplicate delay(...)")
        }
        authored_delay = Some((at, parser.parse_delay_statement(at)))
      }
      Some(Master) => {
        guard authored_master is None else {
          raise Mistake(at, "duplicate master(...)")
        }
        authored_master = Some((at, parser.parse_master_statement(at)))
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
  let (body, bpm, outline) = if song_at is Some(song_at) {
    let (parsed, repeating, bpm) = parser.parse_play_song(song_at, authored_bpm)
    (PlayBody::Arrangement(parsed.song, repeating), bpm, parsed.outline)
  } else {
    guard !parser.at_end() else { raise Mistake(body_at, "empty input") }
    let bpm = authored_bpm.map(declared => declared.1).unwrap_or(DEFAULT_BPM)
    (PlayBody::Pattern(parser.resolve_layers()), bpm, [])
  }
  {
    expressions: parser.expressions,
    body,
    body_at: song_at.unwrap_or(body_at),
    bpm,
    outline,
    solo_sources,
    construction: parser.construction,
    delay: authored_delay
    .map(declared => declared.1)
    .unwrap_or(DelayConfig::default()),
    master: authored_master
    .map(declared => declared.1)
    .unwrap_or(MasterConfig::default()),
    warnings: parser.warnings,
  }
}

///|
/// Parse the `song(` body opened at `song_at`, from after its `(`, and its
/// optional `.repeat()`, returning the song, whether it repeats, and its tempo.
fn Parser::parse_play_song(
  self : Parser,
  song_at : Int32,
  authored_bpm : (Int32, Double)?,
) -> (ParsedSong[ExprId], Bool, Double) raise SourceProblem {
  let parsed = self.parse_song_body(song_at)
  self.skip_whitespace()
  let repeating = if !self.at_end() && self.input[self.pos] == '.' {
    self.pos += 1
    let method_at = self.pos
    let name = self.read_ident()
    guard ArrangementMethod::parse(name) is Some(Repeat) else {
      let message = "unknown song method '\{name}'"
      if method_hint(
          name,
          ArrangementMethod::all().map(ArrangementMethod::name),
        )
        is Some(hint) {
        raise Mistake(method_at, "\{message}; \{hint}")
      }
      raise Mistake(method_at, message)
    }
    let open_at = self.expect_open_paren()
    self.expect_close_paren(open_at)
    true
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
