///|
/// A document of score events, as Mini builds from a score expression.
type ScoreDoc = @pattern.PatternDoc[@score.ScoreEvent]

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
  live : FixedArray[Bool]
  graph : LoweredGraph
  body : PlayBody[ExprId]
  body_at : Int32
  construction : Construction
  info : ScoreInfo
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
/// A parsed score exposes its tempo and arrangement before lowering.
priv struct ParsedSource {
  body : PlayBody[ScoreDoc]
  construction : Construction
  info : ScoreInfo
}

///|
fn ParsedSource::body(self : ParsedSource) -> PlayBody[ScoreDoc] {
  self.body
}

///|
fn ParsedSource::bpm(self : ParsedSource) -> Double {
  self.info.bpm
}

///|
fn ParsedSource::delay(self : ParsedSource) -> DelayConfig {
  self.info.delay
}

///|
fn ParsedSource::master(self : ParsedSource) -> MasterConfig {
  self.info.master
}

///|
/// The tempo of the `bpm(` statement written at `start`, read from after its
/// `(` through its `;`.
fn Parser::parse_bpm_statement(
  self : Parser,
  start : Int32,
) -> Double raise SourceProblem {
  let value = self.parse_bpm(start)
  self.skip_whitespace()
  self.expect_char(';')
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
  guard left_beats > 0.0 else {
    raise Mistake(
      start,
      "delay() requires a finite positive left_beats, got \{left_beats}",
    )
  }
  guard right_beats > 0.0 else {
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
/// A tempo can be written once, either before the music or inside the song.
/// What a player can afford is decided afterwards, by `ParsedSource::admit`.
fn parse_source(
  input : String,
  origins? : SourceMap,
  catalog~ : @sound.Catalog,
) -> ParsedSource raise SourceProblem {
  let score = resolve_score(input, origins?, catalog~)
  let resolved_origins = origins.map(map => {
    map.resolve_origins(score.expressions)
  })
  let exprs = score.graph.nodes
  let anchors = match resolved_origins {
    None => None
    Some(o) => Some(score.graph.attach_origins(o))
  }
  let compiler = @score.ScoreDocCompiler(anchors?)
  let body : PlayBody[ScoreDoc] = match score.body {
    Pattern(root) => {
      let doc = compiler.compile(exprs[root.0]) catch {
        error => raise lowering(error)
      }
      Pattern(doc)
    }
    Arrangement(song, repeat) => {
      let lowered_song = song.map(id => {
        compiler.compile(exprs[id.0]) catch {
          error => raise lowering(error)
        }
      })
      Arrangement(lowered_song, repeat)
    }
  }
  { body, construction: score.construction, info: score.info, }
}

///|
priv struct Header {
  song_at : Int32?
  bpm : Double?
  delay : (Int32, DelayConfig)?
  master : (Int32, MasterConfig)?
}

///|
fn Parser::parse_header(self : Parser) -> Header raise SourceProblem {
  // Top-level `bpm(...)`, `delay(...)`, and `master(...)` declarations.
  let mut authored_bpm : Double? = None
  let mut authored_delay : (Int32, DelayConfig)? = None
  let mut authored_master : (Int32, MasterConfig)? = None
  // Where `song(` opens the body, when it does.
  let song_at : Int32? = while true {
    self.parse_bindings()
    self.skip_whitespace()
    let at = self.pos
    match self.read_call(Declaration::parse) {
      Some(Bpm) => {
        guard authored_bpm is None else {
          raise Mistake(at, "duplicate bpm(...)")
        }
        authored_bpm = Some(self.parse_bpm_statement(at))
      }
      Some(Delay) => {
        guard authored_delay is None else {
          raise Mistake(at, "duplicate delay(...)")
        }
        authored_delay = Some((at, self.parse_delay_statement(at)))
      }
      Some(Master) => {
        guard authored_master is None else {
          raise Mistake(at, "duplicate master(...)")
        }
        authored_master = Some((at, self.parse_master_statement(at)))
      }
      None =>
        break match self.read_call(Arrangement::parse) {
          Some(Song) => Some(at)
          None => None
        }
    }
  } nobreak {
    None
  }
  {
    song_at,
    bpm: authored_bpm,
    delay: authored_delay,
    master: authored_master,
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
  let parser = Parser(input, catalog~)
  let {
    song_at,
    bpm: authored_bpm,
    delay: authored_delay,
    master: authored_master,
  } = parser.parse_header()
  let body_at = parser.pos
  let (body, bpm, outline) = if song_at is Some(song_at) {
    let parsed = parser.parse_song_body(song_at, authored_bpm)
    let repeating = parsed.repeat_at is Some(_)
    let bpm = parsed.song.bpm().unwrap_or(DEFAULT_BPM)
    (PlayBody::Arrangement(parsed.song, repeating), bpm, parsed.outline)
  } else {
    guard !parser.at_end() else { raise Mistake(body_at, "empty input") }
    let bpm = authored_bpm.unwrap_or(DEFAULT_BPM)
    (PlayBody::Pattern(parser.resolve_layers()), bpm, [])
  }
  let live = reachable_expressions(parser.expressions, body)
  let graph = build_pattern_expr_graph(parser.expressions[:], live)
  {
    expressions: parser.expressions,
    live,
    graph,
    body,
    body_at: song_at.unwrap_or(body_at),
    construction: parser.construction,
    info: {
      bpm,
      outline,
      sources: Mini(
        MiniSources(
          catalog,
          origins.map(map => map.definitions).unwrap_or([]),
          graph,
          body,
          outline,
        ),
      ),
      layout: match body {
        Pattern(_) => Loop
        Arrangement(song, repeat) => Song(song.duration(), repeat~)
      },
      delay: authored_delay
      .map(declared => declared.1)
      .unwrap_or(DelayConfig::default()),
      master: authored_master
      .map(declared => declared.1)
      .unwrap_or(MasterConfig::default()),
      warnings: parser.warnings,
    },
  }
}
