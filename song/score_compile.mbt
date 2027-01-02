///|
/// The format owner supplies its maximum query window, not the current tempo.
/// A sealed local score owns its exact prefix, never the writer's reusable slot.
priv struct CompiledScore {
  program : @build.Program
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
  origins : OriginTable
  member_origins : ReadOnlyArray[ReadOnlyArray[MemberOrigin]]
  effects : @compiled.WrittenEffects
}

///|
fn ScoreAudit::compare_words(
  self : ScoreAudit,
  count : Int32,
) -> Unit raise SongProblem {
  guard count <= SCORE_COMPARE_WORDS - self.comparison else {
    raise OverLimit(Exhausted(Construction, self.at))
  }
  self.comparison += count
}

///|
fn MemberOrigin::to_budget_source(
  self : MemberOrigin,
  origins : OriginTable,
  section? : String,
) -> BudgetSource? {
  match (self, origins) {
    (Definition(serial), Text(definitions~, ..)) =>
      definitions
      .get(serial)
      .map(def => Layer(section~, name=def.name, line=def.line))
    (StackBranch(_, index), Programmatic(..)) =>
      Some(StackBranch(section~, index~))
    (StackBranch(stack, index), Text(branches~, ..)) =>
      stack
      .bind(stack_id => branches.get({ stack_id, branch_index: index, }))
      .map(b => Branch(section~, line=b.line, column=b.column, name=b.name))
    _ => None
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
  ScoreTables(self.analyzer.image)
}

///|
/// What is asked of a part, if it plays at all.
fn ScoreAudit::part_query(
  self : ScoreAudit,
  part_index : Int32,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> PartQuery? raise SongProblem {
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
) -> Bool raise SongProblem {
  let tables = self.tables()
  let part_index = self.parts.length()
  if tables.is_song() && !(target is OfflineExport(until~) && until.is_zero()) {
    self.compare_words(tables.comparison_words_of_part(part_index))
  }
  let mut part_cost = empty_cost
  if self.part_query(part_index, window, ticks, target)
    is Some({ part: { root, route, members, .. }, width, time, widening, }) {
    for { layers, comparison_words, } in members {
      self.compare_words(comparison_words)
      part_cost = part_cost +
        cost_of_pattern(
          self.analyzer,
          self.at,
          root~,
          route~,
          layers~,
          width~,
          time~,
        )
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
) -> PeakAudit raise SongProblem {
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
/// The name of the instrument that `pool` plays, or what plays the samples.
fn pool_label(catalog : @palette.Catalog, pool : Int32) -> String {
  if pool == 0 {
    return "sampler"
  }
  for instrument in catalog.instruments() {
    if instrument.sound.pool() == pool {
      return instrument.sound.name()
    }
  }
  abort("no instrument has this pool")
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
fn ScoreAudit::section_name(self : ScoreAudit, part_index : Int32) -> String? {
  self.origins.section_names().get(part_index)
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
      let readers = effect.readers.iter().filter_map(reader => reader)
      @build.Cost(
        @build.effect_read_cost(
          self.analyzer.image,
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
) -> ReadOnlyArray[BudgetShare] raise SongProblem {
  let shares : Array[BudgetShare] = []
  let analyzer = cost_analyzer(self.analyzer.image)
  for part_index, count in snapshot.active {
    if count <= 0 {
      continue
    }
    let section = self.section_name(part_index)
    guard self.part_query(part_index, window, ticks, target)
      is Some({ part: { root, route, members, .. }, width, time, widening, }) else {
      continue
    }
    for member_index, table in members {
      let member_cost = cost_of_pattern(
        analyzer,
        self.at,
        root~,
        route~,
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
        (origin.to_budget_source(self.origins, section?), section) {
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
) -> AuditedPeak raise SongProblem {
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
        spent(QueryCalls, peak.node_visits, PLAYBACK_VISIT_LIMIT),
        spent(QueryPasses, peak.note_visits, PLAYBACK_VISIT_LIMIT),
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
  let steps = match self.origins {
    Text(step_roots~, section_names~, ..) =>
      arrangement_cost_steps(
        step_roots,
        section_names,
        budget,
        usage,
        width.to_double(),
        peak.active[:],
      )
    Programmatic(..) => []
  }
  { heaviest, steps, window: cycles, }
}

///|
fn ScoreAudit::seal(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  pools : ReadOnlyArray[@compiled.PoolProfile],
  target : CompileTarget,
) -> CompiledScore raise SongProblem {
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
  let measured : @layout.MeasuredRecord = {
    ticks,
    node_visits: peak_cost.node_visits,
    note_visits: peak_cost.note_visits,
    notes_made: peak_cost.notes_made,
    notes: peak_cost.notes,
    onset_reads: peak_cost.reads,
    depth: peak_cost.depth,
    highest_milli_bpm: if tables.is_repeating_song() {
      @build.highest_tempo_for(
        tables.0.song_length_num(),
        tables.0.song_length_den(),
        window.span.numerator,
        window.span.denominator,
      )
    } else {
      @meter.MAX_MILLI_BPM
    },
    follower_reads: maxima,
  }
  let measured = measured.to_words()
  let size = self.used + measured.length()
  guard size <= @build.PROGRAM_WORDS else {
    raise OverLimit(Exhausted(CompiledSize, at))
  }
  let image = FixedArray::makei(size, i => {
    if i < self.used {
      tables.0[i]
    } else {
      measured[i - self.used]
    }
  })
  {
    program: @build.seal(image, self.used),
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
