///|
/// The work one block query may do: one third of a 2.667 ms quantum, at
/// 250 ns per counted unit measured in a Chromium AudioWorklet
/// (docs/performance/2026-11-27-playback-admission-sequences.md).
const PLAYBACK_WORK_LIMIT : Double = 3500.0

///|
/// Bound on events returned by one admitted Mini playback query within
/// the player's query window. This excludes dispatches carried from a prior query.
pub const MAX_EVENTS_PER_QUERY : Int32 = 256

///|
/// Query calls nested in one another.

///|
/// Maximum number of top contributors included in a budget diagnostic.
const MAX_HEAVIEST_SHARES : Int32 = 5

///|
/// Use the compiled clock's growth bound for document checks and diagnostics.
/// Growth alone cannot bound an absolute rational numerator as time advances.
/// ClockPath also checks the phase grid for each compiled path.
let playback_magnitude_limit : Double = @song.SCORE_GROWTH.to_double()

///|
fn query_metric_for_budget(
  budget : @song.PlaybackBudget,
) -> @score.QueryCostMetric? {
  match budget {
    EventsPerBlock => Some(Events)
    QueryWork => Some(Work)
    QueryDepth => Some(Depth)
    TimePrecision => Some(Magnitude)
    _ => None
  }
}

///|
fn single_share(
  usage : @song.BudgetUsage,
  source : @song.BudgetSource?,
) -> ReadOnlyArray[@song.BudgetShare] {
  match source {
    None => []
    Some(source) => [@song.BudgetShare(source~, usage~)]
  }
}

///|
fn top_heaviest(
  shares : Array[@song.BudgetShare],
  max_count~ : Int32 = MAX_HEAVIEST_SHARES,
) -> ReadOnlyArray[@song.BudgetShare] {
  let merged : Map[@song.BudgetSource, @song.BudgetUsage] = Map([])
  for share in shares {
    merged.update(share.source, prev => {
      Some(
        match prev {
          Some(existing) => existing + share.usage
          None => share.usage
        },
      )
    })
  }
  let ranked : Array[@song.BudgetShare] = [
    for source, usage in merged if !(usage is Measured(used) && used <= 0.0) => {
      @song.BudgetShare(source~, usage~)
    }
  ]
  ranked.sort_by((a, b) => {
    let cmp = Compare::compare(b.usage, a.usage)
    if cmp != 0 {
      cmp
    } else {
      Compare::compare(a.source, b.source)
    }
  })
  let count = ranked.length().min(max_count)
  ReadOnlyArray::from_array(ranked[:count])
}

///|
/// What an author would call the culprit, if it has a name of its own.
fn ScoreSources::culprit_source(
  self : ScoreSources,
  culprit : @score.CostCulprit,
  section? : String,
) -> @song.BudgetSource? {
  match culprit {
    Reference(_, label=Some(name)) => Some(Layer(section~, name~))
    Reference(_, label=None) => None
    StackBranch(stack, index) => {
      let written_as = match self {
        Mini(sources) => sources.stacks.get(stack).map(stack => stack.id)
      }
      self.branch_source(written_as, index, section?)
    }
  }
}

///|
/// Append what each named part of `expr` spends to `out`, `scale` times. What
/// has no name of its own is counted to the section, which spends `whole`.
fn append_expr_shares(
  out : Array[@song.BudgetShare],
  expr : @score.PatternExpr,
  budget : @song.PlaybackBudget,
  width : Double,
  whole : @song.BudgetUsage,
  sources~ : ScoreSources,
  scale~ : Double = 1.0,
  section? : String,
  anchors? : @score.SourceAnchors,
) -> Unit {
  let mut named = false
  let mut unnamed = @song.BudgetUsage::Measured(0.0)
  if query_metric_for_budget(budget) is Some(metric) {
    for (culprit, value) in expr.cost_shares(metric, width, anchors?) {
      let usage = @song.BudgetUsage::from_double(scale * value)
      match sources.culprit_source(culprit, section?) {
        Some(source) => {
          out.push(@song.BudgetShare(source~, usage~))
          named = true
        }
        None => unnamed = unnamed + usage
      }
    }
  }
  if section is Some(name) {
    // Each share is an upper bound, so together they can pass the whole.
    let usage = if named && unnamed < whole { unnamed } else { whole }
    out.push(@song.BudgetShare(source=Section(name~), usage~))
  }
}

///|
/// Name what in `expr` spends the most.
fn blame_expr(
  expr : @score.PatternExpr,
  width : Double,
  sources : ScoreSources,
  section? : String,
  window? : @time.Span,
  anchors? : @score.SourceAnchors,
) -> @song.Blamer {
  (budget, usage) => {
    let shares : Array[@song.BudgetShare] = []
    append_expr_shares(
      shares,
      expr,
      budget,
      width,
      usage,
      sources~,
      section?,
      anchors?,
    )
    @song.Blame::{ heaviest: top_heaviest(shares), window, }
  }
}

///|
/// What one query spends, apart from its events.
fn query_spendings(
  cost : @score.QueryCost,
  work_limit~ : Double,
  time_scale~ : Double = 1.0,
  blame~ : @song.Blamer = @song.blame_nothing,
) -> Array[@song.Spending] {
  [
    @song.Spending::of(QueryWork, cost.work, work_limit, blame),
    @song.Spending::of(
      QueryDepth,
      cost.depth.to_double(),
      @song.PLAYBACK_DEPTH_LIMIT.to_double(),
      blame,
    ),
    @song.Spending::of(
      TimePrecision,
      cost.magnitude * time_scale,
      playback_magnitude_limit,
      blame,
    ),
  ]
}

///|
/// Check whether `expr` can be lowered without exponential expansion or
/// excessive recursion depth. Evaluated at zero query width so dense-in-time
/// patterns remain parseable while DAGs that expand entries exponentially
/// (such as `let b = a + a; ...`) or nest too deeply are rejected before
/// lowering. Only a live query has to fit the audio callback's deadline.
fn check_expr_compilable(
  expr : @score.PatternExpr,
  sources : ScoreSources,
  anchors? : @score.SourceAnchors,
) -> Unit raise SourceProblem {
  refuse_over(
    query_spendings(
      expr.query_cost(0.0, anchors?),
      work_limit=CAPTURE_WORK_LIMIT,
      blame=blame_expr(expr, 0.0, sources, anchors?),
    ),
  )
}

///|
/// A live player scans the placement table, including fills. The draft
/// checker and the compiler must reserve the same maximum work.
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 128

///|
fn ScoreInfo::admit_parts(
  self : ScoreInfo,
) -> @song.Spending raise SourceProblem {
  let parts = @song.Spending::counted(
    SongParts,
    self.outline.length(),
    PLAYBACK_OCCURRENCE_LIMIT,
  )
  refuse_over([parts])
  parts
}

///|
/// What this source spends in blocks `window` long, or why one query of such a
/// block could cost more than playback affords. Each document is costed as
/// `pattern` lowers it, before it is lowered.
fn ParsedSource::admit(
  self : ParsedSource,
  window : @pattern.QueryWindow,
) -> Array[@song.Spending] raise SourceProblem {
  let parts = self.info.admit_parts()
  let queries = self.admit_queries(window.span)
  self.construction.require_compilable()
  if self.body is Pattern(expr) && !expr.can_loop() {
    raise OverLimit(EntryPeriod)
  }
  [
    parts,
    @song.Spending::counted(
      Construction,
      self.construction.visits(),
      CONSTRUCTION_LIMIT,
    ),
    ..queries,
  ]
}

///|
/// Bound the work of one live playback query.
fn ParsedSource::admit_queries(
  self : ParsedSource,
  span : @time.Rational,
) -> Array[@song.Spending] raise SourceProblem {
  let width = span.to_double()
  let anchors = self.anchors
  match self.body {
    Pattern(expr) => {
      let cost = expr.query_cost(width, anchors?)
      let blame = blame_expr(expr, width, self.info.sources, anchors?)
      let spendings = [
        @song.Spending::of(
          EventsPerBlock,
          cost.events,
          MAX_EVENTS_PER_QUERY.to_double(),
          blame,
        ),
        ..query_spendings(cost, work_limit=PLAYBACK_WORK_LIMIT, blame~),
      ]
      refuse_over(spendings)
      spendings
    }
    Arrangement(song, repeating) => {
      let sections = measure_sections(
        song,
        self.info,
        repeating,
        width,
        anchors?,
      )
      let { depth, precision, } = sections.peak
      let alone = [
        for spending in [depth, precision] if spending is Some(s) => s
      ]
      refuse_over(alone)
      let together = sections.sum(song.duration(), repeating, span)
      refuse_over(together)
      [
        ..sections.placement.iter().map(p => placement_spending(p.0, p.1)),
        ..alone,
        ..together,
      ]
    }
  }
}

///|
priv struct LayerCost {
  expr : @score.PatternExpr
  events : Double
  work : Double
}

///|
/// What one use of a section spends in a window it fills: what grows with the
/// window's width, and what a window of any width spends.
priv struct Spend {
  share : Double
  fixed : Double
}

///|
fn Spend::Spend(whole : Double, fixed~ : Double) -> Spend {
  // Infinity less itself is no number, and nothing is over a limit with that.
  { share: if whole.is_inf() { whole } else { whole - fixed }, fixed, }
}

///|
impl Add for Spend with fn add(self, other) {
  { share: self.share + other.share, fixed: self.fixed + other.fixed, }
}

///|
priv struct SectionCost {
  events : Spend
  work : Spend
  width : Double
  layers : Array[LayerCost]
}

///|
/// Budgets that each layer spends alone, at its most demanding.
priv struct StructuralPeak {
  depth : @song.Spending?
  precision : @song.Spending?
}

///|
priv struct ArrangementPeak {
  events : @song.PeakWindow[Double]
  work : @song.PeakWindow[Double]
}

///|
/// Uses of each section in one window; infinite once a count saturates.
fn section_copies(
  parts : Array[PartOutline],
  counts : ArrayView[Int32],
) -> Map[String, Double] {
  let copies : Map[String, Double] = Map([])
  for i, count in counts {
    if count > 0 {
      let uses = if count < @song.COST_LIMIT {
        count.to_double()
      } else {
        1.0 / 0.0
      }
      copies.update(parts[i].section, prev => Some(prev.unwrap_or(0.0) + uses))
    }
  }
  copies
}

///|
/// What `copies` uses spend. Any number of free ones, even infinite, is free.
fn repeated_cost(copies : Double, each : Double) -> Double {
  if each == 0.0 {
    0.0
  } else {
    copies * each
  }
}

///|
/// The most that the parts touching one window spend in it.
fn window_spend(
  parts : Array[Spend],
  counts : ArrayView[Int32],
  together : Array[Array[Int32]],
) -> Double {
  let mut fixed = 0.0
  for i, count in counts {
    if count > 0 {
      let uses = if count < @song.COST_LIMIT {
        count.to_double()
      } else {
        1.0 / 0.0
      }
      fixed += repeated_cost(uses, parts[i].fixed)
    }
  }
  fixed + @song.most_together(together, counts, i => parts[i].share)
}

///|
/// Count placements on the same windows as the compiler. All uses of a
/// Mini section share its rate and layers, including resized fills.
fn exact_arrangement_peak(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  duration : @time.Rational,
  repeating : Bool,
  window_span : @time.Rational,
  last_start? : @time.Rational,
) -> ArrangementPeak raise SourceProblem {
  let spans = parts.map(p => p.span)
  let together = @song.sounding_together(spans)
  let part_events = parts.map(p => costs[p.section].events)
  let part_work = parts.map(p => costs[p.section].work)
  let mut events = @song.PeakWindow::empty(0.0)
  let mut work = @song.PeakWindow::empty(0.0)
  @song.arrangement_windows(
    spans,
    duration,
    repeating,
    window_span,
    last_start?,
    (at, counts) => {
      let spend = window_spend(part_events, counts, together)
      events = events.record(spend, at, counts)
      let spend = window_spend(part_work, counts, together)
      work = work.record(spend, at, counts)
    },
  ) catch {
    err => raise SourceProblem::from_song(err)
  }
  { events, work, }
}

///|
fn magnitude_limit_error(
  used? : Double,
  source? : @song.BudgetSource,
) -> SourceProblem {
  let usage = match used {
    Some(value) => @song.BudgetUsage::from_double(value)
    None => Overflow
  }
  OverLimit(
    Budget(
      @song.BudgetUse(
        budget=TimePrecision,
        usage~,
        limit=playback_magnitude_limit,
        heaviest=single_share(usage, source),
      ),
    ),
  )
}

///|
/// Measure one section and fold any per-layer structural excess (`QueryDepth`
/// and `TimePrecision`) into `peak`. Additive budgets
/// (`EventsPerBlock` and `QueryWork`) are checked after sweeping the full
/// arrangement so a single section cannot mask a heavier simultaneous overlap.
fn measure_section(
  section : @timeline.Section[@score.PatternExpr],
  name : String,
  window : @time.Span,
  width : Double,
  peak : StructuralPeak,
  info : ScoreInfo,
  anchors? : @score.SourceAnchors,
) -> (SectionCost, StructuralPeak) {
  let rate = section.rate().factor
  let growth = rate.numerator.max(rate.denominator).to_double()
  let local_width = width * rate.to_double()
  let mut events = Spend(0.0, fixed=0.0)
  let mut work = events
  let mut peak = peak
  let layer_costs : Array[LayerCost] = []
  for layer in section.layers() {
    let expr = layer.content
    let cost = expr.query_cost(local_width, anchors?)
    let blame = blame_expr(
      expr,
      local_width,
      info.sources,
      section=name,
      window~,
      anchors?,
    )
    peak = {
      depth: @song.Spending::nearer(
        peak.depth,
        @song.Spending::of(
          QueryDepth,
          cost.depth.to_double(),
          @song.PLAYBACK_DEPTH_LIMIT.to_double(),
          blame,
        ),
      ),
      precision: @song.Spending::nearer(
        peak.precision,
        @song.Spending::of(
          TimePrecision,
          cost.magnitude * growth,
          playback_magnitude_limit,
          blame,
        ),
      ),
    }
    events = events + Spend(cost.events, fixed=cost.fixed_events)
    work = work + Spend(cost.work, fixed=cost.fixed_work)
    layer_costs.push({ expr, events: cost.events, work: cost.work, })
  }
  ({ events, work, width: local_width, layers: layer_costs, }, peak)
}

///|
fn arrangement_shares(
  info : ScoreInfo,
  costs : Map[String, SectionCost],
  peak : @song.PeakWindow[Double],
  budget : @song.PlaybackBudget,
  anchors? : @score.SourceAnchors,
) -> ReadOnlyArray[@song.BudgetShare] {
  let shares : Array[@song.BudgetShare] = []
  for name, count in section_copies(info.outline, peak.active[:]) {
    let section = costs[name]
    for layer in section.layers {
      let weight = match budget {
        EventsPerBlock => layer.events
        _ => layer.work
      }
      append_expr_shares(
        shares,
        layer.expr,
        budget,
        section.width,
        @song.BudgetUsage::from_double(repeated_cost(count, weight)),
        sources=info.sources,
        scale=count,
        section=name,
        anchors?,
      )
    }
  }
  top_heaviest(shares)
}

///|
/// Each occurrence has a local precision budget. Only simultaneous
/// work and events are summed across the arrangement.
priv struct SectionCosts {
  by_name : Map[String, SectionCost]
  peak : StructuralPeak
  /// The finest grid that placing a part in the song needs, and the part.
  placement : (Int64, PartOutline)?
  info : ScoreInfo
  anchors : @score.SourceAnchors?
}

///|
fn placement_spending(grid : Int64, part : PartOutline) -> @song.Spending {
  @song.Spending::of(
    TimePrecision,
    grid.to_double(),
    playback_magnitude_limit,
    (_, usage) => {
      heaviest: single_share(usage, Some(Section(name=part.section))),
      window: Some(part.span),
    },
  )
}

///|
fn measure_sections(
  song : @timeline.Timeline[@score.PatternExpr],
  info : ScoreInfo,
  repeating : Bool,
  width : Double,
  anchors? : @score.SourceAnchors,
) -> SectionCosts raise SourceProblem {
  let occurrences = song.occurrences()
  let repeat_den = if repeating { song.duration().denominator } else { 1L }
  // Validate placement precision throughout the score, including later parts.
  let mut placement : (Int64, PartOutline)? = None
  for part in info.outline {
    let grid = @song.placement_grid(
      part.span.start.denominator,
      part.span.end.denominator,
      repeat_den,
      section=part.section,
    ) catch {
      err => raise SourceProblem::from_song(err)
    }
    if !(placement is Some((finest, _)) && grid <= finest) {
      placement = Some((grid, part))
    }
  }
  let by_name : Map[String, SectionCost] = Map([])
  let mut peak : StructuralPeak = { depth: None, precision: None, }
  for i, part in info.outline {
    let name = part.section
    if !by_name.contains(name) {
      let (cost, next) = measure_section(
        occurrences[i].section,
        name,
        part.span,
        width,
        peak,
        info,
        anchors?,
      )
      by_name[name] = cost
      peak = next
    }
  }
  { by_name, peak, placement, info, anchors, }
}

///|
fn SectionCosts::sum(
  self : SectionCosts,
  duration : @time.Rational,
  repeating : Bool,
  span : @time.Rational,
) -> Array[@song.Spending] raise SourceProblem {
  let outline = self.info.outline
  let { events, work, } = exact_arrangement_peak(
    outline,
    self.by_name,
    duration,
    repeating,
    span,
  )
  fn blame(peak : @song.PeakWindow[Double]) -> @song.Blamer {
    (budget, _) => {
      heaviest: arrangement_shares(
        self.info,
        self.by_name,
        peak,
        budget,
        anchors?=self.anchors,
      ),
      window: Some(
        @song.peak_cycle_window(
          outline.map(p => p.span),
          peak.active[:],
          peak.at,
          span,
        ),
      ),
    }
  }
  [
    @song.Spending::of(
      EventsPerBlock,
      events.value,
      MAX_EVENTS_PER_QUERY.to_double(),
      blame(events),
    ),
    @song.Spending::of(QueryWork, work.value, PLAYBACK_WORK_LIMIT, blame(work)),
  ]
}
