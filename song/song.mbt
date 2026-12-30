///|
/// A device-independent, catalog-validated musical work lowered through Stage 1
/// (`Write -> Project -> Rank`), ready for inspection and Stage-2 compilation
/// into either live real-time playback or finite offline export without re-parsing.
struct Song {
  words : FixedArray[Int32]
  used : Int32
  at : Int32
  catalog : @palette.Catalog
  info : SongInfo
  part_count : Int32
  entry_period_exceeded : Bool
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  places : @compiled.Places
  origins : OriginTable
}

///|
pub fn Song::info(self : Song) -> SongInfo {
  self.info
}

///|
pub fn Song::catalog(self : Song) -> @palette.Catalog {
  self.catalog
}

///|
fn finish_stage1(
  writer : ScoreWriter,
  written : WrittenScore,
  catalog : @palette.Catalog,
  info : SongInfo,
  part_count : Int32,
  origins : OriginTable,
) -> Song raise SongProblem {
  written.check_projection_size()
  let projected = writer.project(written)
  if projected.music is Some(graph) {
    graph.write_index(writer, written.at)
  }
  let used = writer.used
  let words = FixedArray::make(used, 0)
  for i in 0..<used {
    words[i] = writer.words[i]
  }
  {
    words,
    used,
    at: written.at,
    catalog,
    info,
    part_count,
    entry_period_exceeded: projected.entry_period_exceeded,
    member_origins: projected.member_origins,
    places: projected.places,
    origins,
  }
}

///|
/// Lower a programmatic `@score.Pattern` into a playable `Song`.
pub fn from_pattern(
  pattern : @score.Pattern,
  bpm? : Double,
  delay? : DelayConfig,
  master? : MasterConfig,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Song raise SongProblem {
  let expr = pattern.expr()
  let seen : Set[Int32] = Set([])
  let samples : Array[@palette.Sample] = []
  let visits = Ref(0)
  validate_pattern_expr(expr, catalog, visits, 0)
  collect_heard_samples(expr, catalog, seen, samples)
  let info : SongInfo = {
    layout: Loop,
    repeat: None,
    bpm: bpm.unwrap_or(@meter.DEFAULT_BPM),
    delay: delay.unwrap_or(DelayConfig::default()),
    master: master.unwrap_or(MasterConfig::default()),
    samples,
  }
  let writer : ScoreWriter = {
    words: FixedArray::make(SCORE_WORDS, 0),
    used: 0,
  }
  writer.write_header(info, 0)
  writer.pair(0L, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let root = writer.write_pattern_expr(expr, memo)
  finish_stage1(
    writer,
    { body: Loop(root, 0), at: 0, },
    catalog,
    info,
    0,
    OriginTable::empty(),
  )
}

///|
/// Lower a programmatic `@timeline.Timeline[@score.Pattern]` into a playable `Song`.
pub fn from_timeline(
  timeline : @timeline.Timeline[@score.Pattern],
  repeat~ : Bool = false,
  delay? : DelayConfig,
  master? : MasterConfig,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Song raise SongProblem {
  let expr_timeline = timeline.map(@score.Pattern::expr)
  let seen : Set[Int32] = Set([])
  let samples : Array[@palette.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@timeline.Section[@score.PatternExpr]] = []
  let section_names : Array[String] = []
  for occurrence in expr_timeline.occurrences() {
    let section = occurrence.section
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        let expr = layer.content
        validate_pattern_expr(expr, catalog, visits, 0)
        collect_heard_samples(expr, catalog, seen, samples)
      }
    }
    section_names.push(section.id().0)
  }
  let info : SongInfo = {
    layout: Song(expr_timeline.duration(), repeat~),
    repeat: None,
    bpm: expr_timeline.bpm().unwrap_or(@meter.DEFAULT_BPM),
    delay: delay.unwrap_or(DelayConfig::default()),
    master: master.unwrap_or(MasterConfig::default()),
    samples,
  }
  let writer : ScoreWriter = {
    words: FixedArray::make(SCORE_WORDS, 0),
    used: 0,
  }
  writer.write_header(info, 0)
  writer.pair(0L, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let arrangement = collect_written_arrangement(expr_timeline, repeat, section => {
    let layers = section.layers()
    let root = if layers.length() == 1 {
      writer.write_pattern_expr(layers[0].content, memo)
    } else {
      writer.emit(
        Stack(
          layers.map(layer => writer.write_pattern_expr(layer.content, memo)),
          None,
        ),
        0,
      )
    }
    (root, 0)
  })
  finish_stage1(
    writer,
    { body: Arrangement(arrangement), at: 0, },
    catalog,
    info,
    section_names.length(),
    OriginTable::empty(section_names=ReadOnlyArray::from_array(section_names)),
  )
}

///|
/// Lower a Mini-parsed looping pattern with source-identity metadata into a `Song`.
#internal(mini_lowering)
pub fn from_lowered_pattern(
  root_expr : @score.PatternExpr,
  root_at : Int32,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  text : LoweredText,
  info : SongInfo,
  catalog : @palette.Catalog,
) -> Song raise SongProblem {
  let writer : ScoreWriter = {
    words: FixedArray::make(SCORE_WORDS, 0),
    used: 0,
  }
  writer.write_header(info, text.body_at)
  writer.pair(text.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  for expr in all_exprs {
    ignore(writer.write_pattern_expr(expr, memo, text~))
  }
  let root = writer.write_pattern_expr(root_expr, memo, text~)
  finish_stage1(
    writer,
    { body: Loop(root, root_at), at: text.body_at, },
    catalog,
    info,
    0,
    text.origins,
  )
}

///|
/// Lower a Mini-parsed timeline arrangement with source-identity metadata into a `Song`.
#internal(mini_lowering)
pub fn from_lowered_timeline(
  timeline : @timeline.Timeline[(@score.PatternExpr, Int32)],
  repeat~ : Bool,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  text : LoweredText,
  info : SongInfo,
  catalog : @palette.Catalog,
) -> Song raise SongProblem {
  let writer : ScoreWriter = {
    words: FixedArray::make(SCORE_WORDS, 0),
    used: 0,
  }
  writer.write_header(info, text.body_at)
  writer.pair(text.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  for expr in all_exprs {
    ignore(writer.write_pattern_expr(expr, memo, text~))
  }
  let arrangement = collect_written_arrangement(
    timeline,
    repeat,
    section => {
      let (expr, at) = section.layers()[0].content
      (writer.write_pattern_expr(expr, memo, text~), at)
    },
    same_content=(a, b) => physical_equal(a.0, b.0) && a.1 == b.1,
  )
  finish_stage1(
    writer,
    { body: Arrangement(arrangement), at: text.body_at, },
    catalog,
    info,
    timeline.occurrences().length(),
    text.origins,
  )
}

///|
/// Raw Stage-1 word image (for compiler diagnostics and whitebox tests).
#internal(score_compilation)
pub fn Song::stage1_words(self : Song) -> ReadOnlyArray[Int32] {
  ReadOnlyArray::from_iter(self.words.iter())
}

///|
/// Plain integer compilation metrics for compiler invariant tests.
#internal(score_compilation)
pub(all) struct CompileStats {
  calls : Int32
  passes : Int32
  emitted : Int32
  events : Int32
  reads : Int32
  depth : Int32
  comparison : Int32
}

///|
/// Write Mini-lowered expressions into `self` starting at `self.used`,
/// returning `(offset, content)` per expression in `all_exprs` order (for whitebox writer tests).
#internal(score_compilation)
pub fn ScoreWriter::write_lowered_expressions(
  self : ScoreWriter,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  text : LoweredText,
) -> Array[(Int32, @identity.ContentSeed)] raise SongProblem {
  self.pair(text.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let out : Array[(Int32, @identity.ContentSeed)] = []
  for expr in all_exprs {
    let written = self.write_pattern_expr(expr, memo, text~)
    out.push((written.offset, written.content))
  }
  out
}

///|
/// Write a Mini-lowered looping pattern through Stage 1 into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_lowered_pattern_layout(
  self : ScoreWriter,
  root_expr : @score.PatternExpr,
  root_at : Int32,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  text : LoweredText,
  info : SongInfo,
) -> Unit raise SongProblem {
  self.write_header(info, text.body_at)
  self.pair(text.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  for expr in all_exprs {
    ignore(self.write_pattern_expr(expr, memo, text~))
  }
  let root = self.write_pattern_expr(root_expr, memo, text~)
  let written : WrittenScore = { body: Loop(root, root_at), at: text.body_at, }
  written.check_projection_size()
  let projected = self.project(written)
  if projected.entry_period_exceeded {
    raise OverLimit(EntryPeriod)
  }
  if projected.music is Some(graph) {
    graph.write_index(self, written.at)
  }
}

///|
/// Write a Mini-lowered timeline through Stage 1 into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_lowered_timeline_layout(
  self : ScoreWriter,
  timeline : @timeline.Timeline[(@score.PatternExpr, Int32)],
  repeat~ : Bool,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  text : LoweredText,
  info : SongInfo,
) -> Unit raise SongProblem {
  self.write_header(info, text.body_at)
  self.pair(text.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  for expr in all_exprs {
    ignore(self.write_pattern_expr(expr, memo, text~))
  }
  let arrangement = collect_written_arrangement(
    timeline,
    repeat,
    section => {
      let (expr, at) = section.layers()[0].content
      (self.write_pattern_expr(expr, memo, text~), at)
    },
    same_content=(a, b) => physical_equal(a.0, b.0) && a.1 == b.1,
  )
  let written : WrittenScore = {
    body: Arrangement(arrangement),
    at: text.body_at,
  }
  written.check_projection_size()
  let projected = self.project(written)
  if projected.entry_period_exceeded {
    raise OverLimit(EntryPeriod)
  }
  if projected.music is Some(graph) {
    graph.write_index(self, written.at)
  }
}

///|
/// Write a programmatic `@score.Pattern` through Stage 1 into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_pattern_layout(
  self : ScoreWriter,
  pattern : @score.Pattern,
  info : SongInfo,
) -> Unit raise SongProblem {
  self.write_header(info, 0)
  self.pair(0L, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let root = self.write_pattern_expr(pattern.expr(), memo)
  let written : WrittenScore = { body: Loop(root, 0), at: 0, }
  written.check_projection_size()
  let projected = self.project(written)
  if projected.music is Some(graph) {
    graph.write_index(self, written.at)
  }
}

///|
/// Write a programmatic `@timeline.Timeline[@score.Pattern]` through Stage 1 into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_timeline_layout(
  self : ScoreWriter,
  timeline : @timeline.Timeline[@score.Pattern],
  repeat~ : Bool,
  info : SongInfo,
) -> Unit raise SongProblem {
  let expr_timeline = timeline.map(@score.Pattern::expr)
  self.write_header(info, 0)
  self.pair(0L, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let arrangement = collect_written_arrangement(expr_timeline, repeat, section => {
    let layers = section.layers()
    let root = if layers.length() == 1 {
      self.write_pattern_expr(layers[0].content, memo)
    } else {
      self.emit(
        Stack(
          layers.map(layer => self.write_pattern_expr(layer.content, memo)),
          None,
        ),
        0,
      )
    }
    (root, 0)
  })
  let written : WrittenScore = { body: Arrangement(arrangement), at: 0, }
  written.check_projection_size()
  let projected = self.project(written)
  if projected.music is Some(graph) {
    graph.write_index(self, written.at)
  }
}

///|
/// Stage 2 detailed compilation returning full cost and word diagnostics.
fn Song::compile_detail(
  self : Song,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> CompiledScore raise SongProblem {
  guard request.hz > 0 && request.hz <= @compiled.MAX_SAMPLE_RATE else {
    abort("invalid playback format")
  }
  let target : CompileTarget = match export_until {
    None => LivePlayback
    Some(until) => OfflineExport(until~)
  }
  if target is LivePlayback {
    ignore(admit_parts(self.part_count))
    if self.entry_period_exceeded {
      raise OverLimit(EntryPeriod)
    }
  }
  let ticks = 240000L * request.hz.to_int64()
  let buffer = FixedArray::make(SCORE_WORDS, 0)
  for i in 0..<self.used {
    buffer[i] = self.words[i]
  }
  let witness = new_witness(buffer)
  let audit : ScoreAudit = {
    catalog: self.catalog,
    witness,
    at: self.at,
    used: self.used,
    parts: [],
    comparison: 0,
    origins: self.origins,
    member_origins: self.member_origins,
    places: self.places,
  }
  if !ScoreImage(buffer).has_empty_arrangement() {
    while !audit.measure(request.window, ticks, target) {

    }
  }
  audit.seal(request.window, ticks, request.pools, target)
}

///|
/// Stage 2: audit playback budgets for `request` and return sealed output plus
/// plain integer compilation stats (for compiler invariant tests).
#internal(score_compilation)
pub fn Song::compile_measured(
  self : Song,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, SongInfo, Array[Spending], CompileStats) raise SongProblem {
  let compiled = self.compile_detail(request, export_until?)
  let stats : CompileStats = {
    calls: compiled.cost.calls,
    passes: compiled.cost.passes,
    emitted: compiled.cost.emitted,
    events: compiled.cost.events,
    reads: compiled.cost.reads,
    depth: compiled.cost.depth,
    comparison: compiled.comparison,
  }
  (
    @compiled.pack(compiled.program, self.catalog, compiled.places),
    self.info,
    compiled.spendings,
    stats,
  )
}

///|
/// Stage 2: audit playback budgets for `request` (live playback or finite
/// offline export) and seal the executable program.
#internal(score_compilation)
pub fn Song::compile(
  self : Song,
  request : @compiled.Request,
  export_until? : @time.Rational,
) -> (@compiled.Output, SongInfo, Array[Spending]) raise SongProblem {
  let (output, info, spendings, _) = self.compile_measured(
    request,
    export_until?,
  )
  (output, info, spendings)
}
