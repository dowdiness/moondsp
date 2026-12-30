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
  effects : @compiled.WrittenEffects
  origins : OriginTable
  said : Said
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
fn ScoreWriter::scratch() -> ScoreWriter {
  ScoreWriter(FixedArray::make(SCORE_WORDS, 0))
}

///|
fn ScoreWriter::project_and_index(
  self : ScoreWriter,
  written : WrittenScore,
  reject_entry_period~ : Bool = false,
) -> ProjectedScore raise SongProblem {
  written.check_projection_size()
  let projected = self.project(written)
  if reject_entry_period && projected.entry_period_exceeded {
    raise OverLimit(EntryPeriod)
  }
  if projected.music is Some(graph) {
    graph.write_index(self, written.at)
  }
  projected
}

///|
fn ScoreWriter::finish_song(
  self : ScoreWriter,
  written : WrittenScore,
  catalog~ : @palette.Catalog,
  info~ : SongInfo,
  part_count~ : Int32,
  origins~ : OriginTable,
) -> Song raise SongProblem {
  let projected = self.project_and_index(written)
  let used = self.used
  let words = FixedArray::makei(used, i => self.words[i])
  {
    words,
    used,
    at: written.at,
    catalog,
    info,
    part_count,
    entry_period_exceeded: projected.entry_period_exceeded,
    member_origins: projected.member_origins,
    effects: projected.effects,
    origins,
    said: self.said,
  }
}

///|
fn ScoreWriter::write_text_preamble(
  self : ScoreWriter,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
) -> Map[@score.PatternExpr, WrittenNode] raise SongProblem {
  self.write_header(info, source.body_at)
  self.write_int64(source.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  for expr in all_exprs {
    ignore(self.write_pattern_expr(expr, memo, source~))
  }
  memo
}

///|
fn ScoreWriter::write_source_pattern_body(
  self : ScoreWriter,
  root : LocatedExpr,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
) -> WrittenScore raise SongProblem {
  let memo = self.write_text_preamble(all_exprs, source, info~)
  let node = self.write_pattern_expr(root.expr, memo, source~)
  { body: Loop(node, root.at), at: source.body_at, }
}

///|
fn ScoreWriter::write_source_timeline_body(
  self : ScoreWriter,
  timeline : @timeline.Timeline[LocatedExpr],
  repeat~ : Bool,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
) -> WrittenScore raise SongProblem {
  let memo = self.write_text_preamble(all_exprs, source, info~)
  let arrangement = collect_written_arrangement(
    timeline,
    repeat,
    section => {
      let located = section.layers()[0].content
      (self.write_pattern_expr(located.expr, memo, source~), located.at)
    },
    same_content=(a, b) => physical_equal(a.expr, b.expr) && a.at == b.at,
  )
  { body: Arrangement(arrangement), at: source.body_at, }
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
    samples: ReadOnlyArray::from_array(samples),
  }
  let writer = ScoreWriter::scratch()
  writer.write_header(info, 0)
  writer.write_int64(0L, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let root = writer.write_pattern_expr(expr, memo)
  writer.finish_song(
    { body: Loop(root, 0), at: 0, },
    catalog~,
    info~,
    part_count=0,
    origins=Programmatic(section_names=[]),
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
    samples: ReadOnlyArray::from_array(samples),
  }
  let writer = ScoreWriter::scratch()
  writer.write_header(info, 0)
  writer.write_int64(0L, 0)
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
  writer.finish_song(
    { body: Arrangement(arrangement), at: 0, },
    catalog~,
    info~,
    part_count=section_names.length(),
    origins=Programmatic(section_names=ReadOnlyArray::from_array(section_names)),
  )
}

///|
/// Lower a repeating `@timeline.RepeatingTimeline[@score.Pattern]` into a playable `Song`.
pub fn from_repeating_timeline(
  timeline : @timeline.RepeatingTimeline[@score.Pattern],
  delay? : DelayConfig,
  master? : MasterConfig,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Song raise SongProblem {
  from_timeline(timeline.0, repeat=true, delay?, master?, catalog~)
}

///|
/// Build a `Song` from a Mini-parsed looping pattern with source-identity metadata.
#internal(mini_lowering)
pub fn from_source_pattern(
  root : LocatedExpr,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
  catalog~ : @palette.Catalog,
) -> Song raise SongProblem {
  let writer = ScoreWriter::scratch()
  let written = writer.write_source_pattern_body(root, all_exprs, source, info~)
  writer.finish_song(
    written,
    catalog~,
    info~,
    part_count=0,
    origins=source.origins,
  )
}

///|
/// Build a `Song` from a Mini-parsed timeline arrangement with source-identity metadata.
#internal(mini_lowering)
pub fn from_source_timeline(
  timeline : @timeline.Timeline[LocatedExpr],
  repeat~ : Bool,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
  catalog~ : @palette.Catalog,
) -> Song raise SongProblem {
  let writer = ScoreWriter::scratch()
  let written = writer.write_source_timeline_body(
    timeline,
    repeat~,
    all_exprs,
    source,
    info~,
  )
  writer.finish_song(
    written,
    catalog~,
    info~,
    part_count=timeline.occurrences().length(),
    origins=source.origins,
  )
}

///|
/// Plain integer compilation metrics for compiler invariant tests.
#internal(score_compilation)
pub(all) struct CompileStats {
  node_visits : Int32
  note_visits : Int32
  notes_made : Int32
  notes : Int32
  reads : Int32
  depth : Int32
  comparison : Int32
}

///|
/// Write Mini-parsed expressions into `self` starting at `self.used`,
/// returning `(offset, content)` per expression in `all_exprs` order (for whitebox writer tests).
#internal(score_compilation)
pub fn ScoreWriter::write_source_expressions(
  self : ScoreWriter,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
) -> Array[(Int32, @identity.ContentSeed)] raise SongProblem {
  self.write_int64(source.epoch, 0)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let out : Array[(Int32, @identity.ContentSeed)] = []
  for expr in all_exprs {
    let written = self.write_pattern_expr(expr, memo, source~)
    out.push((written.offset, written.content))
  }
  out
}

///|
/// Write and index a Mini-parsed looping pattern into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_source_pattern_layout(
  self : ScoreWriter,
  root : LocatedExpr,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
) -> Unit raise SongProblem {
  let written = self.write_source_pattern_body(root, all_exprs, source, info~)
  ignore(self.project_and_index(written, reject_entry_period=true))
}

///|
/// Write and index a Mini-parsed timeline into `self`.
#internal(score_compilation)
pub fn ScoreWriter::write_source_timeline_layout(
  self : ScoreWriter,
  timeline : @timeline.Timeline[LocatedExpr],
  repeat~ : Bool,
  all_exprs : ReadOnlyArray[@score.PatternExpr],
  source : SourceMap,
  info~ : SongInfo,
) -> Unit raise SongProblem {
  let written = self.write_source_timeline_body(
    timeline,
    repeat~,
    all_exprs,
    source,
    info~,
  )
  ignore(self.project_and_index(written, reject_entry_period=true))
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
    ignore(check_part_limit(self.part_count))
    if self.entry_period_exceeded {
      raise OverLimit(EntryPeriod)
    }
  }
  let ticks = 240000L * request.hz.to_int64()
  let buffer = FixedArray::make(SCORE_WORDS, 0)
  for i in 0..<self.used {
    buffer[i] = self.words[i]
  }
  let analyzer = cost_analyzer(buffer)
  let audit : ScoreAudit = {
    catalog: self.catalog,
    analyzer,
    at: self.at,
    used: self.used,
    parts: [],
    comparison: 0,
    origins: self.origins,
    member_origins: self.member_origins,
    effects: self.effects,
  }
  if audit.tables().part_count() > 0 {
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
    node_visits: compiled.cost.node_visits,
    note_visits: compiled.cost.note_visits,
    notes_made: compiled.cost.notes_made,
    notes: compiled.cost.notes,
    reads: compiled.cost.reads,
    depth: compiled.cost.depth,
    comparison: compiled.comparison,
  }
  (
    @compiled.pack(compiled.program, self.catalog, compiled.effects),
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
