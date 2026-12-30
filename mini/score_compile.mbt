///|
/// The format owner supplies its maximum query window, not the current tempo.
/// A sealed local score owns its exact prefix, never the writer's reusable slot.
priv struct CompiledScore {
  program : @build.Program
  words : FixedArray[Int32]
  ticks : Int64
  window : @pattern.QueryWindow
  cost : ScoreCost[Int32]
  comparison : Int32
  /// Of the budgets that compiling decides.
  spendings : Array[Spending]
  effects : @compiled.WrittenEffects
}

///|
/// Whether a score is being compiled for real-time playback or finite offline export.
priv enum CompileTarget {
  LivePlayback
  OfflineExport(until~ : @time.Rational)
}

///|
priv struct ScoreAudit {
  catalog : @palette.Catalog
  analyzer : CostAnalyzer
  at : Int32
  used : Int32
  parts : Array[ScoreCost[Amount]]
  mut comparison : Int32
  info : ScoreInfo
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  effects : @compiled.WrittenEffects
}

///|
/// The compiler owns the partial image until the final step. Dropping a job
/// at any yield point cancels it; no cancellation is a source diagnostic.
priv enum ScoreStage {
  Resolve(PlaybackInput)
  Write(PendingScore)
  Project(ScoreWriter, WrittenScore, ScoreInfo)
  Rank(ScoreWriter, ProjectedScore, Int32, ScoreInfo)
  Measure(ScoreAudit)
  Seal(ScoreAudit)
  Finished
}

///|
priv struct ScoreJob {
  mut stage : ScoreStage
  catalog : @palette.Catalog
  window : @pattern.QueryWindow
  ticks : Int64
  pools : ReadOnlyArray[@compiled.PoolProfile]
  buffer : FixedArray[Int32]
  target : CompileTarget
}

///|
fn ScoreAudit::compare_words(
  self : ScoreAudit,
  count : Int32,
) -> Unit raise SourceProblem {
  guard count <= SCORE_COMPARE_WORDS - self.comparison else {
    raise OverLimit(Exhausted(Construction, self.at))
  }
  self.comparison += count
}

///|
fn MemberOrigin::to_budget_source(
  self : MemberOrigin,
  definitions : Map[Int64, String],
  info : ScoreInfo,
  section? : String,
) -> BudgetSource? {
  match self {
    Definition(serial) =>
      definitions
      .get(serial)
      .map(name => info.sources.layer_source(name, section?))
    StackBranch(stack, index) =>
      info.sources.branch_source(stack, index, section?)
    Anonymous => None
  }
}

///|
/// What one part is asked in a window.
priv struct PartQuery {
  part : @build.PartTable
  width : @time.Rational
  time : TimeBounds
  /// How often the part's own width goes into the window. An export asks only
  /// for what it plays of a part.
  widening : Double
}

///|
fn ScoreAudit::tables(self : ScoreAudit) -> @build.ScoreTables {
  ScoreTables(self.analyzer.words())
}

///|
/// What is asked of a part, if it plays at all.
fn ScoreAudit::part_query(
  self : ScoreAudit,
  part_index : Int32,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> PartQuery? raise SourceProblem {
  let tables = self.tables()
  let mut grid = ticks
  let mut asked = window.span
  if target is OfflineExport(until~) {
    if until.is_zero() {
      return None
    }
    if until < asked {
      asked = until
    }
  }
  if tables.is_song() {
    let part_grid = tables.grid_of_part(part_index) catch {
      error => raise cost_problem(error)
    }
    grid = common_grid(grid, part_grid)
    if target is OfflineExport(until~) {
      let cycles = tables.cycles_of_part(part_index)
      if cycles.start >= until {
        return None
      }
      let stop = if cycles.end < until { cycles.end } else { until }
      let played = stop.sub_checked(cycles.start) catch {
        _ => raise magnitude_limit_error()
      }
      if played < asked {
        asked = played
      }
    }
  }
  let part = tables.part(part_index)
  let { rate, .. } = part
  let width = asked.mul_checked(rate) catch {
    _ => raise magnitude_limit_error()
  }
  let time = TimeBounds(grid).scaled(num=rate.numerator, den=rate.denominator) catch {
    error => raise cost_problem(error)
  }
  Some({
    part,
    width,
    time,
    widening: window.span.to_double() / asked.to_double(),
  })
}

///|
fn ScoreAudit::measure(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> Bool raise SourceProblem {
  let tables = self.tables()
  let part_index = self.parts.length()
  if tables.is_song() && !(target is OfflineExport(until~) && until.is_zero()) {
    self.compare_words(tables.comparison_words_of_part(part_index))
  }
  let mut part_cost = empty_cost
  if self.part_query(part_index, window, ticks, target)
    is Some({ part: { root, members, .. }, width, time, widening, }) {
    for { layers, comparison_words, } in members {
      self.compare_words(comparison_words)
      part_cost = part_cost +
        cost_of_pattern(self.analyzer, self.at, root~, layers~, width~, time~)
    }
    part_cost = part_cost.map(amount => amount.widened(widening))
  }
  self.parts.push(part_cost)
  self.parts.length() == tables.part_count()
}

///|
priv struct PeakAudit {
  peaks : ScoreCost[PeakWindow[Cost]]
  eff_width : @time.Rational
}

///|
/// The most that the parts touching one window spend in it.
fn window_cost(
  parts : Array[Amount],
  counts : ArrayView[Int32],
  together : Array[Array[Int32]],
) -> Cost {
  let mut count = @build.Cost(0)
  let mut fixed = @build.Cost(0)
  for i, uses in counts {
    if uses > 0 {
      let used = parts[i].in_turn(@build.Cost(uses))
      count = count + used.count
      fixed = fixed + used.fixed
    }
  }
  let share = most_together(together, counts, i => parts[i].share)
  Amount::{ count, share, fixed, }.most()
}

///|
/// Independent maxima: the busiest window need not be the one with most
/// events. Examine starts immediately after a part enters the window.
fn ScoreAudit::peak(
  self : ScoreAudit,
  width : @time.Rational,
  target : CompileTarget,
) -> PeakAudit raise SourceProblem {
  let tables = self.tables()
  if !tables.is_song() {
    let peaks = self.parts[0].map(amount => PeakWindow::{
      value: amount.most(),
      at: @time.Rational::from_int(0),
      active: [1],
    })
    return { peaks, eff_width: width, }
  }
  let none = empty_cost.map(_ => PeakWindow::empty(@build.Cost(0)))
  let (eff_width, last_start) = match target {
    LivePlayback => (width, None)
    OfflineExport(until~) => {
      if until.numerator == 0L {
        return { peaks: none, eff_width: until, }
      }
      let w = if until < width { until } else { width }
      let last = until.sub_checked(w) catch {
        _ => raise magnitude_limit_error()
      }
      (w, Some(last))
    }
  }
  let spans = Array::makei(self.parts.length(), i => tables.cycles_of_part(i))
  let together = sounding_together(spans)
  let node_visits = self.parts.map(part => part.node_visits)
  let note_visits = self.parts.map(part => part.note_visits)
  let notes_made = self.parts.map(part => part.notes_made)
  let notes = self.parts.map(part => part.notes)
  let reads = self.parts.map(part => part.reads)
  let mut peaks = none
  arrangement_windows(
    spans,
    tables.song_length(),
    tables.is_repeating_song(),
    eff_width,
    last_start?,
    (at, counts) => {
      let record = (peak : PeakWindow[Cost], parts) => {
        peak.record(window_cost(parts, counts, together), at, counts)
      }
      let mut depth = peaks.depth
      for i, uses in counts {
        if uses > 0 {
          depth = depth.max(self.parts[i].depth)
        }
      }
      peaks = {
        node_visits: record(peaks.node_visits, node_visits),
        note_visits: record(peaks.note_visits, note_visits),
        notes_made: record(peaks.notes_made, notes_made),
        notes: record(peaks.notes, notes),
        reads: record(peaks.reads, reads),
        depth,
      }
    },
  )
  { peaks, eff_width, }
}

///|
/// `pool` as `pool_of` numbers it: the name of its instrument here.
fn pool_label(catalog : @palette.Catalog, pool : Int32) -> String {
  if pool == 0 {
    "sampler"
  } else {
    catalog.instruments()[pool - INSTRUMENT_BASE].sound.name()
  }
}

///|
/// The counts that a compiled score spends on `budget`, if it counts any.
fn[N] score_cost_spent(self : ScoreCost[N], budget : PlaybackBudget) -> N? {
  match budget {
    QueryCalls => Some(self.node_visits)
    EmittedRows => Some(self.notes_made)
    EventsPerBlock => Some(self.notes)
    BlockReads => Some(self.reads)
    QueryPasses => Some(self.note_visits)
    _ => None
  }
}

///|
fn ScoreAudit::definition_names(self : ScoreAudit) -> Map[Int64, String] {
  let names : Map[Int64, String] = Map([])
  if self.info.sources is Mini(sources) {
    for def in sources.definitions() {
      names[def.id.serial] = def.name
    }
  }
  names
}

///|
fn ScoreAudit::section_name(self : ScoreAudit, part_index : Int32) -> String? {
  if part_index < self.info.outline.length() {
    Some(self.info.outline[part_index].section)
  } else {
    None
  }
}

///|
fn follower_reads(max_voices : Int32, maximum : Int32) -> Int64 {
  max_voices.to_int64() * maximum.to_int64()
}

///|
fn saturating_add_i64(a : Int64, b : Int64) -> Int64 {
  let max_i64 = 0x7fff_ffff_ffff_ffffL
  if b > max_i64 - a {
    max_i64
  } else {
    a + b
  }
}

///|
/// How many reads each effect costs in a block. Its values are read once in it.
fn ScoreAudit::effect_reads(self : ScoreAudit) -> Array[Cost] {
  [
    for effect in self.effects.written => {
      let readers = effect.readers.iter().filter(reader => reader != 0)
      @build.Cost(
        @build.effect_read_cost(
          self.analyzer.words(),
          effect.marks,
          ReadOnlyArray::from_iter(readers),
        ),
      )
    }
  ]
}

///|
/// Measure the members in the peak window again, one by one, to rank them.
fn ScoreAudit::attribute_budget(
  self : ScoreAudit,
  budget : PlaybackBudget,
  snapshot : PeakWindow[Cost],
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  maxima : FixedArray[Int32],
) -> ReadOnlyArray[BudgetShare] raise SourceProblem {
  let definitions = self.definition_names()
  let shares : Array[BudgetShare] = []
  let analyzer = cost_analyzer(self.analyzer.words())
  for part_index, count in snapshot.active {
    if count <= 0 {
      continue
    }
    let section = self.section_name(part_index)
    guard self.part_query(part_index, window, ticks, target)
      is Some({ part: { root, members, .. }, width, time, widening, }) else {
      continue
    }
    for member_index, table in members {
      let member_cost = cost_of_pattern(
        analyzer,
        self.at,
        root~,
        layers=table.layers,
        width~,
        time~,
      )
      guard score_cost_spent(member_cost, budget) is Some(amount) else {
        continue
      }
      let spent = amount.widened(widening).in_turn(@build.Cost(count)).most()
      guard spent > @build.Cost(0) else { continue }
      let origin = self.member_origins
        .get(part_index)
        .bind(row => row.get(member_index))
        .unwrap_or(Anonymous)
      let source = match
        (origin.to_budget_source(definitions, self.info, section?), section) {
        (None, Some(name)) => Some(BudgetSource::Section(name~))
        (named, _) => named
      }
      if source is Some(source) {
        let usage = cost_usage(spent)
        shares.push(BudgetShare(source~, usage~))
      }
    }
  }
  if budget is BlockReads {
    for number, reads in self.effect_reads() {
      let { effect, .. } = self.effects.written[number]
      let source = SoundAfter(name=self.catalog.effects()[effect].name)
      shares.push(BudgetShare(source~, usage=cost_usage(reads)))
    }
    for pool_index, maximum in maxima {
      if maximum > 0 {
        let reads = follower_reads(pools[pool_index].max_voices, maximum).to_double()
        if reads > 0.0 {
          shares.push(
            BudgetShare(
              source=PoolFollowers(pool=pool_label(self.catalog, pool_index)),
              usage=Measured(reads),
            ),
          )
        }
      }
    }
  }
  top_heaviest(shares)
}

///|
/// The peak a compiled score spends, by budget.
priv struct AuditedPeak {
  peak : ScoreCost[PeakWindow[Cost]]
  maxima : FixedArray[Int32]
  spendings : Array[Spending]
}

///|
fn ScoreAudit::audit_peak(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target : CompileTarget,
) -> AuditedPeak raise SourceProblem {
  let { peaks: notes, eff_width, } = self.peak(window.span, target)
  // The effects are read in each block, whatever starts in it.
  let effect_reads = self
    .effect_reads()
    .fold(init=@build.Cost(0), (sum, reads) => sum + reads)
  let reads = { ..notes.reads, value: notes.reads.value + effect_reads, }
  let peak = { ..notes, reads, }
  let maxima = most_follower_reads(
    self.analyzer,
    self.at,
    pools,
    effects=self.effects,
    catalog=self.catalog,
  )
  let followers = for i, maximum in maxima; sum = 0L {
    continue saturating_add_i64(
        sum,
        follower_reads(pools[i].max_voices, maximum),
      )
  } nobreak {
    sum
  }
  fn spent(
    budget : PlaybackBudget,
    spent_in : PeakWindow[Cost],
    limit : Double,
  ) -> Spending {
    let blame = (budget, usage) => {
      self.blame(
        budget, usage, spent_in, eff_width, window, ticks, pools, target, maxima,
      )
    }
    { budget, usage: cost_usage(spent_in.value), limit, blame, }
  }
  let reads = spent(BlockReads, peak.reads, @build.READ_LIMIT.to_double())
  // An export has no deadline, so its visits refuse nothing.
  let queries = match target {
    LivePlayback =>
      [
        spent(QueryCalls, peak.node_visits, PLAYBACK_WORK_LIMIT),
        spent(QueryPasses, peak.note_visits, PLAYBACK_WORK_LIMIT),
      ]
    OfflineExport(_) => []
  }
  {
    peak,
    maxima,
    spendings: [
      spent(EventsPerBlock, peak.notes, MAX_EVENTS_PER_QUERY.to_double()),
      spent(EmittedRows, peak.notes_made, NOTE_LIMIT.to_double()),
      { ..reads, usage: reads.usage + Measured(followers.to_double()), },
      ..queries,
    ],
  }
}

///|
/// Name what spends the most of `budget` in the window `peak`.
fn ScoreAudit::blame(
  self : ScoreAudit,
  budget : PlaybackBudget,
  usage : BudgetUsage,
  peak : PeakWindow[Cost],
  width : @time.Rational,
  window : @pattern.QueryWindow,
  ticks : Int64,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target : CompileTarget,
  maxima : FixedArray[Int32],
) -> Blame {
  let tables = self.tables()
  let cycles : @time.Span? = if tables.is_song() && !peak.active.is_empty() {
    let spans = Array::makei(self.parts.length(), i => tables.cycles_of_part(i))
    Some(peak_cycle_window(spans, peak.active[:], peak.at, width))
  } else {
    None
  }
  let heaviest = self.attribute_budget(
    budget, peak, window, ticks, target, pools, maxima,
  ) catch {
    // It repeats some of the queries that found the peak.
    error => abort("cannot measure a score again: \{error}")
  }
  let steps = self.info.cost_steps(
    budget,
    usage,
    width.to_double(),
    peak.active[:],
  )
  { heaviest, steps, window: cycles, }
}

///|
fn ScoreAudit::seal(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target : CompileTarget,
) -> CompiledScore raise SourceProblem {
  let tables = self.tables()
  let audited = self.audit_peak(window, ticks, pools, target)
  refuse_over(audited.spendings)
  let peak_cost = audited.peak.map(peak => {
    peak.value.admitted(CONSTRUCTION_LIMIT)
  })
  let maxima = audited.maxima
  if !tables.is_song() {
    for count in tables.comparison_words_of_ranks(self.used) {
      self.compare_words(count)
    }
  }
  let at = self.at
  let size = self.used + @build.MEASURED_WORDS + pools.length()
  guard size <= @build.PROGRAM_WORDS else {
    raise OverLimit(Exhausted(CompiledSize, at))
  }
  let image = FixedArray::make(size, 0)
  for i in 0..<self.used {
    image[i] = tables.0[i]
  }
  let writer : ScoreWriter = { words: image, used: self.used, }
  // The `MEASURED_WORDS`, and then those of the pools.
  writer.pair(ticks, at)
  writer.rational(window.span, at)
  for
    field in [
      peak_cost.node_visits,
      peak_cost.note_visits,
      peak_cost.notes_made,
      peak_cost.notes,
      peak_cost.reads,
      peak_cost.depth,
      self.comparison,
    ] {
    let pos = writer.reserve(1, at)
    image[pos] = field
  }
  for maximum in maxima {
    let pos = writer.reserve(1, at)
    image[pos] = maximum
  }
  {
    program: @build.seal(image, self.used),
    words: image,
    ticks,
    window,
    cost: peak_cost,
    comparison: self.comparison,
    spendings: [
      ..audited.spendings,
      Spending::counted(
        CompiledSize,
        tables.member_count(),
        @build.MEMBER_LIMIT,
      ),
      Spending::counted(CompiledSize, self.used, SCORE_WORDS),
      Spending::counted(
        Construction,
        self.analyzer.spent_budget(),
        CONSTRUCTION_LIMIT,
      ),
      Spending::counted(Construction, self.comparison, SCORE_COMPARE_WORDS),
    ],
    effects: self.effects,
  }
}

///|
fn ScoreJob::advance(self : ScoreJob) -> CompiledScore? raise SourceProblem {
  let stage = self.stage
  let live = self.target is LivePlayback
  self.stage = Finished
  self.stage = match stage {
    Resolve(input) => Write(Text(input.resolve()))
    Write(Text(tracked)) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Project(writer, writer.write_text(tracked, live~), tracked.score.info)
    }
    Write(Composed(composed)) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Project(writer, writer.write_composed(composed, live~), composed.info)
    }
    Project(writer, written, info) =>
      Rank(writer, writer.project(written, live~), written.at, info)
    Rank(writer, projected, at, info) => {
      if projected.music is Some(graph) {
        graph.write_index(writer, at)
      }
      let analyzer = cost_analyzer(self.buffer)
      let audit : ScoreAudit = {
        catalog: self.catalog,
        analyzer,
        at,
        used: writer.used,
        parts: [],
        comparison: 0,
        info,
        member_origins: projected.member_origins,
        effects: projected.effects,
      }
      if audit.tables().part_count() == 0 {
        Seal(audit)
      } else {
        Measure(audit)
      }
    }
    Measure(audit) => {
      let finished = audit.measure(self.window, self.ticks, self.target)
      if finished {
        Seal(audit)
      } else {
        Measure(audit)
      }
    }
    Seal(audit) =>
      return Some(audit.seal(self.window, self.ticks, self.pools, self.target))
    Finished => abort("score job already consumed")
  }
  None
}

///|
fn compile_score(
  input : PlaybackInput,
  window : @pattern.QueryWindow,
  hz : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
) -> ScoreJob {
  score_job(Resolve(input), input.catalog, window, hz, pools)
}

///|
fn score_job(
  stage : ScoreStage,
  catalog : @palette.Catalog,
  window : @pattern.QueryWindow,
  hz : Int32,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target~ : CompileTarget = LivePlayback,
) -> ScoreJob {
  guard hz > 0 && hz <= @compiled.MAX_SAMPLE_RATE else {
    abort("invalid playback format")
  }
  {
    stage,
    catalog,
    window,
    pools,
    ticks: 240000L * hz.to_int64(),
    buffer: FixedArray::make(SCORE_WORDS, 0),
    target,
  }
}
