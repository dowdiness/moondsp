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
  places : @compiled.Places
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
  witness : CostWitness
  at : Int32
  used : Int32
  parts : Array[ScoreCost[Amount]]
  mut comparison : Int32
  info : ScoreInfo
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  places : @compiled.Places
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
/// Whether a compiled score image encodes a single looping pattern or a song.
priv enum ScoreKindTag {
  SinglePattern
  OneShotSong
  RepeatingSong
}

///|
/// Unboxed read-only view over a compiled score image's word array.
priv struct ScoreImage(FixedArray[Int32])

///|
/// Unboxed offset of one occurrence row in a song's arrangement table.
priv struct OccurrenceRow(Int32)

///|
/// Unboxed offset of a material table (root node + member list).
priv struct MaterialTable(Int32)

///|
/// Unboxed offset of a single-pattern score's rank table.
priv struct RankTable(Int32)

///|
/// Unboxed offset of one member row inside a rank table.
priv struct MemberRow(Int32)

///|
fn ScoreImage::kind(self : ScoreImage) -> ScoreKindTag {
  match self.0[@build.HEADER_KIND] {
    @build.KIND_LOOP => SinglePattern
    @build.KIND_REPEATING_SONG => RepeatingSong
    _ => OneShotSong
  }
}

///|
fn ScoreImage::is_arrangement(self : ScoreImage) -> Bool {
  !(self.kind() is SinglePattern)
}

///|
fn ScoreImage::body_offset(self : ScoreImage) -> Int32 {
  self.0[@build.HEADER_TABLE]
}

///|
fn ScoreImage::song_duration(self : ScoreImage) -> @time.Rational {
  score_fraction(self.0, self.body_offset())
}

///|
fn ScoreImage::song_period_denominator(self : ScoreImage) -> Int64 {
  match self.kind() {
    RepeatingSong => score_i64(self.0, self.body_offset() + 2)
    SinglePattern | OneShotSong => 1L
  }
}

///|
fn ScoreImage::occurrence_count(self : ScoreImage) -> Int32 {
  self.0[self.body_offset() + 4]
}

///|
fn ScoreImage::has_empty_arrangement(self : ScoreImage) -> Bool {
  self.is_arrangement() && self.occurrence_count() == 0
}

///|
fn ScoreImage::part_count(self : ScoreImage) -> Int32 {
  match self.kind() {
    SinglePattern => 1
    OneShotSong | RepeatingSong => self.occurrence_count()
  }
}

///|
fn ScoreImage::material_for_part(
  self : ScoreImage,
  index : Int32,
) -> MaterialTable {
  match self.kind() {
    SinglePattern => MaterialTable(self.body_offset())
    OneShotSong | RepeatingSong =>
      MaterialTable(self.0[self.occurrence(index).section_offset(self)])
  }
}

///|
fn ScoreImage::member_count(self : ScoreImage) -> Int32 {
  for i in 0..<self.part_count(); sum = 0 {
    continue sum + self.material_for_part(i).member_count(self)
  } nobreak {
    sum
  }
}

///|
fn ScoreImage::occurrence(self : ScoreImage, index : Int32) -> OccurrenceRow {
  let body = self.body_offset()
  OccurrenceRow(body + 5 + self.0[body + 4] + 10 * index)
}

///|
fn ScoreImage::rank_table(self : ScoreImage, used : Int32) -> RankTable {
  RankTable(self.0[used - 1])
}

///|
fn RankTable::entry_count(self : RankTable, image : ScoreImage) -> Int32 {
  image.0[self.0]
}

///|
fn RankTable::row(
  self : RankTable,
  image : ScoreImage,
  index : Int32,
) -> MemberRow {
  MemberRow(image.0[self.0 + index + 1])
}

///|
fn MemberRow::comparison_words(self : MemberRow, image : ScoreImage) -> Int32 {
  let w = image.0
  let size = w[self.0 + 2]
  let arity = w[self.0 + 3 + size]
  // A concatenation with k leaves has fewer than k internal nodes.
  4 + size + (if w[self.0 + 1] == OVERLAY { 2 * arity } else { arity })
}

///|
fn OccurrenceRow::section_offset(
  self : OccurrenceRow,
  image : ScoreImage,
) -> Int32 {
  image.0[self.0 + 1]
}

///|
fn OccurrenceRow::cycle_span(
  self : OccurrenceRow,
  image : ScoreImage,
) -> @time.Span {
  @time.Span(
    score_fraction(image.0, self.0 + 2),
    score_fraction(image.0, self.0 + 6),
  )
}

///|
fn OccurrenceRow::placement_grid(
  self : OccurrenceRow,
  image : ScoreImage,
  period_den : Int64,
) -> Int64 raise SourceProblem {
  placement_grid(
    score_i64(image.0, self.0 + 4),
    score_i64(image.0, self.0 + 8),
    period_den,
  )
}

///|
fn OccurrenceRow::comparison_words(
  self : OccurrenceRow,
  image : ScoreImage,
) -> Int32 {
  let name_length = image.0[image.0[self.0]]
  1 + (name_length + 3) / 4 + 8
}

///|
fn MaterialTable::root_node(self : MaterialTable, image : ScoreImage) -> Int32 {
  image.0[self.0]
}

///|
fn MaterialTable::member_count(
  self : MaterialTable,
  image : ScoreImage,
) -> Int32 {
  image.0[self.0 + 1]
}

///|
fn MaterialTable::member_offset(
  self : MaterialTable,
  image : ScoreImage,
  index : Int32,
) -> Int32 {
  image.0[self.0 + 2 + index]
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
  material : MaterialTable
  width : @time.Rational
  clock : ClockPath
  /// How often the part's own width goes into the window. An export asks only
  /// for what it plays of a part.
  widening : Double
}

///|
fn ScoreAudit::part_query_setup(
  self : ScoreAudit,
  part_index : Int32,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> PartQuery? raise SourceProblem {
  let image = ScoreImage(self.witness.words())
  let kind = image.kind()
  let mut grid = ticks
  let mut eff_span = window.span
  if target is OfflineExport(until~) {
    if until.numerator == 0L {
      return None
    }
    if until < eff_span {
      eff_span = until
    }
  }
  let (material, rate) = match kind {
    SinglePattern => (MaterialTable(image.body_offset()), one_cycle)
    OneShotSong | RepeatingSong => {
      let row = image.occurrence(part_index)
      let section = row.section_offset(image)
      let placement = row.placement_grid(image, image.song_period_denominator())
      grid = common_grid(grid, placement)
      if target is OfflineExport(until~) {
        let span = row.cycle_span(image)
        if span.start >= until {
          return None
        }
        let stop = if span.end < until { span.end } else { until }
        let overlap = stop.sub_checked(span.start) catch {
          _ => raise magnitude_limit_error()
        }
        if overlap < eff_span {
          eff_span = overlap
        }
      }
      (MaterialTable(image.0[section]), score_fraction(image.0, section + 1))
    }
  }
  let width = eff_span.mul_checked(rate) catch {
    _ => raise magnitude_limit_error()
  }
  let clock_path = ClockPath(grid)
  let growth = clock_path_scaled(clock_path, rate.numerator, rate.denominator)
  Some({
    material,
    width,
    clock: growth,
    widening: window.span.to_double() / eff_span.to_double(),
  })
}

///|
fn ScoreAudit::measure(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> Bool raise SourceProblem {
  let image = ScoreImage(self.witness.words())
  let kind = image.kind()
  let part_index = self.parts.length()
  if !(kind is SinglePattern) &&
    !(target is OfflineExport(until~) && until.is_zero()) {
    self.compare_words(image.occurrence(part_index).comparison_words(image))
  }
  guard self.part_query_setup(part_index, window, ticks, target)
    is Some({ material, width, clock, widening, }) else {
    self.parts.push(empty_cost)
    return kind is SinglePattern ||
      self.parts.length() == image.occurrence_count()
  }
  let mut part_cost = empty_cost
  let root = material.root_node(image)
  for member_index in 0..<material.member_count(image) {
    let entry = material.member_offset(image, member_index)
    if kind is SinglePattern {
      self.compare_words(image.0[image.0[entry + 4]] + 7)
    }
    part_cost = part_cost +
      query_cost(
        self.witness,
        self.at,
        root~,
        choice=member_choices(image.0, entry),
        width~,
        clock~,
      )
  }
  self.parts.push(part_cost.map(amount => amount.widened(widening)))
  kind is SinglePattern || self.parts.length() == image.occurrence_count()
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
/// events. Examine starts immediately after an occurrence enters the window.
fn ScoreAudit::peak(
  self : ScoreAudit,
  width : @time.Rational,
  target : CompileTarget,
) -> PeakAudit raise SourceProblem {
  let image = ScoreImage(self.witness.words())
  if image.kind() is SinglePattern {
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
  let spans = Array::makei(self.parts.length(), i => {
    image.occurrence(i).cycle_span(image)
  })
  let together = sounding_together(spans)
  let calls = self.parts.map(part => part.calls)
  let passes = self.parts.map(part => part.passes)
  let emitted = self.parts.map(part => part.emitted)
  let events = self.parts.map(part => part.events)
  let reads = self.parts.map(part => part.reads)
  let mut peaks = none
  arrangement_windows(
    spans,
    image.song_duration(),
    image.kind() is RepeatingSong,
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
        calls: record(peaks.calls, calls),
        passes: record(peaks.passes, passes),
        emitted: record(peaks.emitted, emitted),
        events: record(peaks.events, events),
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
    QueryCalls => Some(self.calls)
    EmittedRows => Some(self.emitted)
    EventsPerBlock => Some(self.events)
    BlockReads => Some(self.reads)
    QueryPasses => Some(self.passes)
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
fn ScoreAudit::place_reads(self : ScoreAudit) -> Array[Cost] {
  [
    for place in self.places.written => {
      let readers = place.readers.iter().filter(reader => reader != 0)
      @build.Cost(
        @build.effect_read_cost(
          self.witness.words(),
          place.ways,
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
  let image = ScoreImage(self.witness.words())
  let definitions = self.definition_names()
  let shares : Array[BudgetShare] = []
  let scratch = new_witness(self.witness.words())
  for part_index, count in snapshot.active {
    if count <= 0 {
      continue
    }
    let section = self.section_name(part_index)
    guard self.part_query_setup(part_index, window, ticks, target)
      is Some({ material, width, clock, widening, }) else {
      continue
    }
    let root = material.root_node(image)
    for member_index in 0..<material.member_count(image) {
      let entry = material.member_offset(image, member_index)
      let choice = member_choices(image.0, entry)
      let member_cost = query_cost(
        scratch,
        self.at,
        root~,
        choice~,
        width~,
        clock~,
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
    for place, reads in self.place_reads() {
      let { effect, .. } = self.places.written[place]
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
  let places = self
    .place_reads()
    .fold(init=@build.Cost(0), (sum, reads) => sum + reads)
  let reads = { ..notes.reads, value: notes.reads.value + places, }
  let peak = { ..notes, reads, }
  let maxima = follower_maxima(
    self.witness,
    self.at,
    pools,
    places=self.places,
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
  // An export has no deadline, so its calls and passes refuse nothing.
  let queries = match target {
    LivePlayback =>
      [
        spent(QueryCalls, peak.calls, PLAYBACK_WORK_LIMIT),
        spent(QueryPasses, peak.passes, PLAYBACK_WORK_LIMIT),
      ]
    OfflineExport(_) => []
  }
  {
    peak,
    maxima,
    spendings: [
      spent(EventsPerBlock, peak.events, MAX_EVENTS_PER_QUERY.to_double()),
      spent(EmittedRows, peak.emitted, SCORE_ROWS.to_double()),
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
  let image = ScoreImage(self.witness.words())
  let cycles : @time.Span? = if image.is_arrangement() &&
    !peak.active.is_empty() {
    let spans = Array::makei(self.parts.length(), i => {
      image.occurrence(i).cycle_span(image)
    })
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
  let w = self.witness.words()
  let image_view = ScoreImage(w)
  let audited = self.audit_peak(window, ticks, pools, target)
  refuse_over(audited.spendings)
  let peak_cost = audited.peak.map(peak => {
    peak.value.admitted(CONSTRUCTION_LIMIT)
  })
  let maxima = audited.maxima
  if image_view.kind() is SinglePattern {
    let rank_table = image_view.rank_table(self.used)
    for i in 0..<rank_table.entry_count(image_view) {
      self.compare_words(
        rank_table.row(image_view, i).comparison_words(image_view),
      )
    }
  }
  let at = self.at
  let size = self.used + 13 + pools.length()
  guard size <= @build.PROGRAM_WORDS else {
    raise OverLimit(Exhausted(CompiledSize, at))
  }
  let image = FixedArray::make(size, 0)
  for i in 0..<self.used {
    image[i] = w[i]
  }
  let writer : ScoreWriter = { words: image, used: self.used, }
  writer.pair(ticks, at)
  writer.rational(window.span, at)
  for
    field in [
      peak_cost.calls,
      peak_cost.passes,
      peak_cost.emitted,
      peak_cost.events,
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
        image_view.member_count(),
        @build.MEMBER_LIMIT,
      ),
      Spending::counted(CompiledSize, self.used, SCORE_WORDS),
      Spending::counted(
        Construction,
        self.witness.spent_budget(),
        CONSTRUCTION_LIMIT,
      ),
      Spending::counted(Construction, self.comparison, SCORE_COMPARE_WORDS),
    ],
    places: self.places,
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
      let witness = new_witness(self.buffer)
      let audit : ScoreAudit = {
        catalog: self.catalog,
        witness,
        at,
        used: writer.used,
        parts: [],
        comparison: 0,
        info,
        member_origins: projected.member_origins,
        places: projected.places,
      }
      if ScoreImage(self.buffer).has_empty_arrangement() {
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
