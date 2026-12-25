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
const PLAYBACK_DEPTH_LIMIT : Int32 = @build.DEPTH_LIMIT

///|
/// Maximum number of top contributors included in a budget diagnostic.
const MAX_HEAVIEST_SHARES : Int32 = 5

///|
/// Use the compiled clock's growth bound for document checks and diagnostics.
/// Growth alone cannot bound an absolute rational numerator as time advances.
/// ClockPath also checks the phase grid for each compiled path.
let playback_magnitude_limit : Double = SCORE_GROWTH.to_double()

///|
/// What a score spends on one budget, and what explaining it needs.
priv struct Spending[P] {
  budget : PlaybackBudget
  usage : BudgetUsage
  limit : Double
  context : P
}

///|
fn[P] Spending::of(
  budget : PlaybackBudget,
  used : Double,
  limit : Double,
  context : P,
) -> Spending[P] {
  { budget, usage: BudgetUsage::from_double(used), limit, context, }
}

///|
fn[P] Spending::is_over(self : Spending[P]) -> Bool {
  match self.usage {
    Measured(used) => used > self.limit
    Overflow => true
  }
}

///|
fn BudgetUsage::ratio(self : BudgetUsage, limit : Double) -> Double {
  match self {
    Measured(used) if limit > 0.0 => used / limit
    _ => 1.0 / 0.0
  }
}

///|
/// The spending nearest its limit, or furthest past it. The first of equals.
fn[P] Spending::nearer(
  self : Spending[P]?,
  other : Spending[P],
) -> Spending[P]? {
  match self {
    Some(best) if !(other.usage.ratio(other.limit) >
      best.usage.ratio(best.limit)) => self
    _ => Some(other)
  }
}

///|
/// The spending that refuses the score, if any is over its limit.
fn[P] refusal(spendings : Array[Spending[P]]) -> Spending[P]? {
  for next in spendings; worst = None {
    continue if next.is_over() { Spending::nearer(worst, next) } else { worst }
  } nobreak {
    worst
  }
}

///|
fn query_metric_for_budget(
  budget : PlaybackBudget,
) -> @pattern.QueryCostMetric? {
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
  usage : BudgetUsage,
  source : BudgetSource?,
) -> ReadOnlyArray[BudgetShare] {
  match source {
    None => []
    Some(source) => [BudgetShare(source~, usage~)]
  }
}

///|
fn top_heaviest(
  shares : Array[BudgetShare],
  max_count~ : Int32 = MAX_HEAVIEST_SHARES,
) -> ReadOnlyArray[BudgetShare] {
  let merged : Map[BudgetSource, BudgetUsage] = Map([])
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
  let ranked : Array[BudgetShare] = [
    for source, usage in merged if !(usage is Measured(used) && used <= 0.0) => {
      BudgetShare(source~, usage~)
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
fn resolve_culprit(
  culprit : @pattern.CostCulprit,
  section? : String,
) -> BudgetSource? {
  match culprit {
    Reference(_, label=Some(name)) => Some(Layer(section~, name~))
    Reference(_, label=None) => section.map(name => Section(name~))
    StackBranch(_, index) => Some(StackBranch(section~, index~))
  }
}

///|
/// Append attributed shares for one `PatternExpr` (scaled by `scale`) to `out`,
/// falling back to `Section(section)` when no finer culprit is available.
fn append_expr_shares(
  out : Array[BudgetShare],
  expr : @score.PatternExpr,
  budget : PlaybackBudget,
  width : Double,
  fallback_usage : BudgetUsage,
  scale~ : Double = 1.0,
  section? : String,
  anchors? : @score.SourceAnchors,
) -> Unit {
  let mut attributed = false
  if query_metric_for_budget(budget) is Some(metric) {
    for (culprit, value) in expr.cost_shares(metric, width, anchors?) {
      let used = scale * value
      if used > 0.0 && resolve_culprit(culprit, section?) is Some(source) {
        out.push(BudgetShare(source~, usage=BudgetUsage::from_double(used)))
        attributed = true
      }
    }
  }
  if !attributed && section is Some(name) {
    if !(fallback_usage is Measured(used) && used <= 0.0) {
      out.push(BudgetShare(source=Section(name~), usage=fallback_usage))
    }
  }
}

///|
fn expr_shares(
  expr : @score.PatternExpr,
  budget : PlaybackBudget,
  width : Double,
  usage : BudgetUsage,
  section? : String,
  anchors? : @score.SourceAnchors,
) -> ReadOnlyArray[BudgetShare] {
  let shares : Array[BudgetShare] = []
  append_expr_shares(shares, expr, budget, width, usage, section?, anchors?)
  top_heaviest(shares)
}

///|
/// What one query spends, apart from its events.
fn query_spendings(
  cost : @pattern.QueryCost,
  work_limit~ : Double,
  time_scale~ : Double = 1.0,
) -> Array[Spending[Unit]] {
  [
    Spending::of(QueryWork, cost.work, work_limit, ()),
    Spending::of(
      QueryDepth,
      cost.depth.to_double(),
      PLAYBACK_DEPTH_LIMIT.to_double(),
      (),
    ),
    Spending::of(
      TimePrecision,
      cost.magnitude * time_scale,
      playback_magnitude_limit,
      (),
    ),
  ]
}

///|
fn live_spendings(cost : @pattern.QueryCost) -> Array[Spending[Unit]] {
  [
    Spending::of(
      EventsPerBlock,
      cost.events,
      MAX_EVENTS_PER_QUERY.to_double(),
      (),
    ),
    ..query_spendings(cost, work_limit=PLAYBACK_WORK_LIMIT),
  ]
}

///|
fn[P] Spending::explain(
  self : Spending[P],
  heaviest : ReadOnlyArray[BudgetShare],
  window? : @time.Span,
) -> BudgetUse {
  let { budget, usage, limit, .. } = self
  { budget, usage, limit, window, heaviest, }
}

///|
/// Name what in `expr` spends the most.
fn[P] Spending::explain_expr(
  self : Spending[P],
  expr : @score.PatternExpr,
  width : Double,
  section? : String,
  window? : @time.Span,
  anchors? : @score.SourceAnchors,
) -> BudgetUse {
  self.explain(
    expr_shares(expr, self.budget, width, self.usage, section?, anchors?),
    window?,
  )
}

///|
/// Check whether `expr` can be lowered without exponential expansion or
/// excessive recursion depth. Evaluated at zero query width so dense-in-time
/// patterns remain parseable while DAGs that expand entries exponentially
/// (such as `let b = a + a; ...`) or nest too deeply are rejected before
/// lowering. Only a live query has to fit the audio callback's deadline.
fn check_expr_compilable(
  expr : @score.PatternExpr,
  anchors? : @score.SourceAnchors,
) -> Unit raise SourceProblem {
  let cost = expr.query_cost(0.0, anchors?)
  if refusal(query_spendings(cost, work_limit=CAPTURE_WORK_LIMIT)) is Some(over) {
    raise OverLimit(PlaybackBudget(over.explain_expr(expr, 0.0, anchors?)))
  }
}

///|
/// A live player scans the placement table, including fills. The draft
/// checker and the compiler must reserve the same maximum work.
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 128

///|
fn ScoreInfo::check_playback_layout(
  self : ScoreInfo,
) -> Unit raise SourceProblem {
  if self.outline.length() > PLAYBACK_OCCURRENCE_LIMIT {
    raise OverLimit(Occurrences)
  }
}

///|
/// This source, admitted for blocks `window` long, or why one query of such a
/// block could cost more than playback affords. Each document is costed as
/// `pattern` lowers it, before it is lowered.
fn ParsedSource::admit(
  self : ParsedSource,
  window : @pattern.QueryWindow,
) -> Unit raise SourceProblem {
  self.info.check_playback_layout()
  self.check_window(window.span())
  self.construction.require_compilable()
  if self.body is Pattern(expr) && !expr.can_loop() {
    raise OverLimit(EntryPeriod)
  }
}

///|
/// Bound the work of one live playback query.
fn ParsedSource::check_window(
  self : ParsedSource,
  span : @time.Rational,
) -> Unit raise SourceProblem {
  let width = span.to_double()
  let anchors = self.anchors
  match self.body {
    Pattern(expr) =>
      if refusal(live_spendings(expr.query_cost(width, anchors?))) is Some(over) {
        raise OverLimit(
          PlaybackBudget(
            over.explain_expr(expr, width, anchors?).by_line(self.info),
          ),
        )
      }
    Arrangement(song, repeating) => {
      let sections = measure_sections(
        song,
        self.info.outline,
        repeating,
        width,
        anchors?,
      )
      if refusal(sections.structural()) is Some(over) {
        raise OverLimit(PlaybackBudget(sections.explain_structural(over)))
      }
      let sum = sections.sum(
        self.info.outline,
        song.duration(),
        repeating,
        span,
      )
      if refusal(sum) is Some(over) {
        raise OverLimit(
          PlaybackBudget(sections.explain_sum(over, self.info.outline, span)),
        )
      }
    }
  }
}

///|
/// What one live query spends on each budget that the parsed source decides,
/// explained. The same figures as `check_window`, for a source it accepts.
fn ParsedSource::budget_uses(
  self : ParsedSource,
  span : @time.Rational,
) -> Array[BudgetUse] raise SourceProblem {
  let width = span.to_double()
  let anchors = self.anchors
  match self.body {
    Pattern(expr) =>
      live_spendings(expr.query_cost(width, anchors?)).map(s => {
        s.explain_expr(expr, width, anchors?).by_line(self.info)
      })
    Arrangement(song, repeating) => {
      let outline = self.info.outline
      let sections = measure_sections(song, outline, repeating, width, anchors?)
      [
        ..sections.placement.iter().map(p => placement_use(sections.finest, p)),
        ..sections.structural().map(s => sections.explain_structural(s)),
        ..sections
        .sum(outline, song.duration(), repeating, span)
        .map(s => sections.explain_sum(s, outline, span)),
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
priv struct SectionCost {
  events : Double
  work : Double
  width : Double
  layers : Array[LayerCost]
}

///|
priv struct StructuralContext {
  expr : @score.PatternExpr
  width : Double
  section : String
  window : @time.Span
}

///|
/// Budgets that each layer spends alone, at its most demanding.
priv struct StructuralPeak {
  depth : Spending[StructuralContext]?
  precision : Spending[StructuralContext]?
}

///|
priv struct ArrangementPeak {
  events : PeakWindow[Double]
  work : PeakWindow[Double]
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
      let uses = if count < COST_LIMIT { count.to_double() } else { 1.0 / 0.0 }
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
/// Count placements on the same windows as the compiler. All uses of a
/// Mini section share its rate and layers, including resized fills. Add
/// their integer multiplicities before multiplying by the cost of one use.
fn exact_arrangement_peak(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  duration : @time.Rational,
  repeating : Bool,
  window_span : @time.Rational,
  last_start? : @time.Rational,
) -> ArrangementPeak raise SourceProblem {
  let mut events = PeakWindow::empty(0.0)
  let mut work = PeakWindow::empty(0.0)
  arrangement_windows(
    parts.map(p => p.span),
    duration,
    repeating,
    window_span,
    last_start?,
    (at, counts) => {
      let copies = section_copies(parts, counts[:])
      let (window_events, window_work) = for
        name, count in copies
        ev = 0.0, wk = 0.0 {
        let cost = costs[name]
        continue ev + repeated_cost(count, cost.events),
          wk + repeated_cost(count, cost.work)
      } nobreak {
        (ev, wk)
      }
      events = events.record(window_events, at, counts)
      work = work.record(window_work, at, counts)
    },
  )
  { events, work, }
}

///|
fn magnitude_limit_error(
  used? : Double,
  source? : BudgetSource,
) -> SourceProblem {
  let usage = match used {
    Some(value) => BudgetUsage::from_double(value)
    None => Overflow
  }
  OverLimit(
    PlaybackBudget(
      BudgetUse(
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
  section : @song.Section[@score.PatternExpr],
  name : String,
  window : @time.Span,
  width : Double,
  peak : StructuralPeak,
  anchors? : @score.SourceAnchors,
) -> (SectionCost, StructuralPeak) {
  let rate = section.rate().factor()
  let growth = rate.numerator.max(rate.denominator).to_double()
  let local_width = width * rate.to_double()
  let mut events = 0.0
  let mut work = 0.0
  let mut peak = peak
  let layer_costs : Array[LayerCost] = []
  for layer in section.layers() {
    let expr = layer.content()
    let cost = expr.query_cost(local_width, anchors?)
    let ctx : StructuralContext = {
      expr,
      width: local_width,
      section: name,
      window,
    }
    peak = {
      depth: Spending::nearer(
        peak.depth,
        Spending::of(
          QueryDepth,
          cost.depth.to_double(),
          PLAYBACK_DEPTH_LIMIT.to_double(),
          ctx,
        ),
      ),
      precision: Spending::nearer(
        peak.precision,
        Spending::of(
          TimePrecision,
          cost.magnitude * growth,
          playback_magnitude_limit,
          ctx,
        ),
      ),
    }
    events += cost.events
    work += cost.work
    layer_costs.push({ expr, events: cost.events, work: cost.work, })
  }
  ({ events, work, width: local_width, layers: layer_costs, }, peak)
}

///|
fn arrangement_shares(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  peak : PeakWindow[Double],
  budget : PlaybackBudget,
  anchors? : @score.SourceAnchors,
) -> ReadOnlyArray[BudgetShare] {
  let shares : Array[BudgetShare] = []
  for name, count in section_copies(parts, peak.active[:]) {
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
        BudgetUsage::from_double(repeated_cost(count, weight)),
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
  /// The part whose place in the song needs the finest grid.
  placement : PartOutline?
  finest : Int64
  anchors : @score.SourceAnchors?
}

///|
fn placement_use(grid : Int64, part : PartOutline) -> BudgetUse {
  let usage = Measured(grid.to_double())
  {
    budget: TimePrecision,
    usage,
    limit: playback_magnitude_limit,
    window: Some(part.span),
    heaviest: single_share(usage, Some(Section(name=part.section))),
  }
}

///|
fn measure_sections(
  song : @song.Song[@score.PatternExpr],
  outline : Array[PartOutline],
  repeating : Bool,
  width : Double,
  anchors? : @score.SourceAnchors,
) -> SectionCosts raise SourceProblem {
  let occurrences = song.occurrences()
  let repeat_den = if repeating { song.duration().denominator } else { 1L }
  // Validate placement precision throughout the score, including later parts.
  let mut finest = 0L
  let mut placement : PartOutline? = None
  for part in outline {
    let grid = placement_grid(
      part.span.start.denominator,
      part.span.end.denominator,
      repeat_den,
      section=part.section,
    )
    if grid > finest {
      finest = grid
      placement = Some(part)
    }
  }
  let by_name : Map[String, SectionCost] = Map([])
  let mut peak : StructuralPeak = { depth: None, precision: None, }
  for i, part in outline {
    let name = part.section
    if !by_name.contains(name) {
      let (cost, next) = measure_section(
        occurrences[i].section(),
        name,
        part.span,
        width,
        peak,
        anchors?,
      )
      by_name[name] = cost
      peak = next
    }
  }
  { by_name, peak, finest, placement, anchors, }
}

///|
fn SectionCosts::structural(
  self : SectionCosts,
) -> Array[Spending[StructuralContext]] {
  [
    for s in [self.peak.depth, self.peak.precision] if s is Some(s) => s
  ]
}

///|
fn SectionCosts::explain_structural(
  self : SectionCosts,
  spending : Spending[StructuralContext],
) -> BudgetUse {
  let { expr, width, section, window, } = spending.context
  spending.explain_expr(expr, width, section~, window~, anchors?=self.anchors)
}

///|
fn SectionCosts::sum(
  self : SectionCosts,
  outline : Array[PartOutline],
  duration : @time.Rational,
  repeating : Bool,
  span : @time.Rational,
) -> Array[Spending[PeakWindow[Double]]] raise SourceProblem {
  let peak = exact_arrangement_peak(
    outline,
    self.by_name,
    duration,
    repeating,
    span,
  )
  [
    Spending::of(
      EventsPerBlock,
      peak.events.value,
      MAX_EVENTS_PER_QUERY.to_double(),
      peak.events,
    ),
    Spending::of(QueryWork, peak.work.value, PLAYBACK_WORK_LIMIT, peak.work),
  ]
}

///|
fn SectionCosts::explain_sum(
  self : SectionCosts,
  spending : Spending[PeakWindow[Double]],
  outline : Array[PartOutline],
  span : @time.Rational,
) -> BudgetUse {
  let peak = spending.context
  let window = peak_cycle_window(
    outline.map(p => p.span),
    peak.active[:],
    peak.at,
    span,
  )
  let heaviest = arrangement_shares(
    outline,
    self.by_name,
    peak,
    spending.budget,
    anchors?=self.anchors,
  )
  spending.explain(heaviest, window~)
}
