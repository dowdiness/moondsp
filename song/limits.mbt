///|
fn query_metric_for_budget(budget : PlaybackBudget) -> @score.QueryCostMetric? {
  match budget {
    EventsPerBlock => Some(Events)
    QueryWork => Some(Work)
    QueryDepth => Some(Depth)
    TimePrecision => Some(Magnitude)
    _ => None
  }
}

///|
/// What to count for the steps of a budget. Nesting grows by one with each call,
/// so its steps would say nothing.
fn step_metric(budget : PlaybackBudget) -> @score.QueryCostMetric? {
  match query_metric_for_budget(budget) {
    Some(Depth) => None
    metric => metric
  }
}

///|
/// The way through the heaviest branch of each stack, from a literal up to the
/// root of this chain, in a query `width` cycles wide.
#internal(mini_lowering)
pub fn CostStepNode::steps(
  self : CostStepNode,
  budget : PlaybackBudget,
  width : Double,
  costs : @score.QueryCosts,
) -> Array[CostStep] {
  guard step_metric(budget) is Some(metric) else { return [] }
  let steps : Array[CostStep] = []
  for node = self {
    if node.label is Some({ position, code, }) {
      steps.push({
        position: Some(position),
        code,
        usage: BudgetUsage::from_double(
          costs.of(node.expr, width).metric(metric),
        ),
      })
    }
    match node.next {
      End => break
      Chain(child) => continue child
      Branches(children) => {
        guard children is [first, .. rest] else { break }
        // The first of equals. The copy of `.off` leads back to what it copies.
        let best = rest.fold(
            init=(first, costs.of(first.expr, width).metric(metric)),
            (best, child) => {
              let spent = costs.of(child.expr, width).metric(metric)
              if spent > best.1 {
                (child, spent)
              } else {
                best
              }
            },
          ).0
        continue best
      }
    }
  }
  steps.rev_in_place()
  steps
}

///|
/// The steps to all that sounds in a window `width` cycles wide, where each part
/// is `active` so many times and the whole spends `usage`.
fn arrangement_cost_steps(
  step_roots : Map[String?, CostStepNode],
  section_names : ReadOnlyArray[String],
  budget : PlaybackBudget,
  usage : BudgetUsage,
  width : Double,
  active : ArrayView[Int32],
  anchors? : @score.SourceAnchors,
) -> Array[CostStep] {
  guard step_metric(budget) is Some(metric) else { return [] }
  let costs = @score.QueryCosts(anchors?)
  if step_roots.get(None) is Some(root) {
    return root.steps(budget, width, costs)
  }
  let mut parts = 0.0
  let mut heaviest : (CostStepNode, Double)? = None
  for section, copies in section_copies(section_names, active) {
    guard! step_roots.get(Some(section)) is Some(root)
    let spent = repeated_cost(copies, costs.of(root.expr, width).metric(metric))
    if !(heaviest is Some((_, most)) && spent <= most) {
      heaviest = Some((root, spent))
    }
    parts += copies
  }
  guard heaviest is Some((root, _)) else { return [] }
  let steps = root.steps(budget, width, costs)
  if parts > 1.0 {
    let code = "\{format_bound_number(parts)} parts played in one block"
    steps.push({ position: None, code, usage, })
  }
  steps
}

///|
fn default_culprit_source(
  culprit : @score.CostCulprit,
  section : String?,
) -> BudgetSource? {
  match culprit {
    Reference(_, label=Some(name)) => Some(Layer(section~, name~, line=None))
    Reference(_, label=None) => None
    StackBranch(_, index) => Some(StackBranch(section~, index=index + 1))
  }
}

///|
/// Append what each named part of `expr` spends to `out`, `scale` times. What
/// has no name of its own is counted to the section, which spends `whole`.
fn append_expr_shares(
  out : Array[BudgetShare],
  expr : @score.PatternExpr,
  budget : PlaybackBudget,
  width : Double,
  whole : BudgetUsage,
  culprit_source~ : (@score.CostCulprit, String?) -> BudgetSource?,
  scale~ : Double = 1.0,
  section? : String,
  anchors? : @score.SourceAnchors,
) -> Unit {
  let mut named = false
  let mut unnamed = BudgetUsage::Measured(0.0)
  if query_metric_for_budget(budget) is Some(metric) {
    for (culprit, value) in expr.cost_shares(metric, width, anchors?) {
      let usage = BudgetUsage::from_double(scale * value)
      match culprit_source(culprit, section) {
        Some(source) => {
          out.push(BudgetShare(source~, usage~))
          named = true
        }
        None => unnamed = unnamed + usage
      }
    }
  }
  if section is Some(name) {
    // Each share is an upper bound, so together they can pass the whole.
    let usage = if named && unnamed < whole { unnamed } else { whole }
    out.push(BudgetShare(source=Section(name~), usage~))
  }
}

///|
/// Name what in `expr` spends the most.
fn blame_expr(
  expr : @score.PatternExpr,
  width : Double,
  culprit_source : (@score.CostCulprit, String?) -> BudgetSource?,
  step_root? : CostStepNode,
  section? : String,
  window? : @time.Span,
  anchors? : @score.SourceAnchors,
) -> Blamer {
  (budget, usage) => {
    let shares : Array[BudgetShare] = []
    append_expr_shares(
      shares,
      expr,
      budget,
      width,
      usage,
      culprit_source~,
      section?,
      anchors?,
    )
    let steps = match step_root {
      Some(root) => root.steps(budget, width, @score.QueryCosts(anchors?))
      None => []
    }
    Blame::{ heaviest: top_heaviest(shares), steps, window, }
  }
}

///|
/// What one query spends, apart from its events.
fn query_spendings(
  cost : @score.QueryCost,
  work_limit~ : Double,
  time_scale~ : Double = 1.0,
  blame~ : Blamer = blame_nothing,
) -> Array[Spending] {
  [
    Spending::of(QueryWork, cost.work, work_limit, blame),
    Spending::of(
      QueryDepth,
      cost.depth.to_double(),
      PLAYBACK_DEPTH_LIMIT.to_double(),
      blame,
    ),
    Spending::of(
      TimePrecision,
      cost.magnitude * time_scale,
      playback_magnitude_limit,
      blame,
    ),
  ]
}

///|
/// Check whether `expr` stays within static work, depth, and time-precision
/// budgets at `width`.
#internal(mini_lowering)
pub fn check_expr_limits(
  expr : @score.PatternExpr,
  width : Double,
  work_limit~ : Double = PLAYBACK_WORK_LIMIT,
  time_scale~ : Double = 1.0,
  from_cycle_start~ : Bool = false,
  anchors? : @score.SourceAnchors,
  culprit_source? : (@score.CostCulprit, String?) -> BudgetSource?,
  step_root? : CostStepNode,
) -> Unit raise SongProblem {
  let cost = expr.query_cost(width, anchors?, from_cycle_start~)
  let blame = match culprit_source {
    Some(resolve) => blame_expr(expr, width, resolve, step_root?, anchors?)
    None => blame_nothing
  }
  refuse_over(query_spendings(cost, work_limit~, time_scale~, blame~))
}

///|
/// Bound the work of one live playback query for a looping pattern expression.
#internal(mini_lowering)
pub fn check_pattern_limits(
  expr : @score.PatternExpr,
  span : @time.Rational,
  anchors? : @score.SourceAnchors,
  culprit_source~ : (@score.CostCulprit, String?) -> BudgetSource? = default_culprit_source,
  step_root? : CostStepNode,
) -> Array[Spending] raise SongProblem {
  let width = span.to_double()
  let cost = expr.query_cost(width, anchors?)
  let blame = blame_expr(expr, width, culprit_source, step_root?, anchors?)
  let spendings = [
    Spending::of(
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

///|
/// Bound the work of one live playback query for a timeline arrangement.
#internal(mini_lowering)
pub fn check_timeline_limits(
  song : @timeline.Timeline[@score.PatternExpr],
  section_names : ReadOnlyArray[String],
  repeating~ : Bool,
  span : @time.Rational,
  anchors? : @score.SourceAnchors,
  culprit_source~ : (@score.CostCulprit, String?) -> BudgetSource? = default_culprit_source,
  step_roots? : Map[String?, CostStepNode],
) -> Array[Spending] raise SongProblem {
  let width = span.to_double()
  let sections = measure_sections(
    song,
    section_names,
    repeating,
    width,
    culprit_source,
    step_roots?,
    anchors?,
  )
  let { depth, precision, } = sections.peak
  let alone = [ for spending in [depth, precision] if spending is Some(s) => s ]
  refuse_over(alone)
  let together = sections.sum(song.duration(), repeating, span)
  refuse_over(together)
  [
    ..sections.placement.iter().map(PlacementGrid::to_spending),
    ..alone,
    ..together,
  ]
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
#valtype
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
  depth : Spending?
  precision : Spending?
}

///|
priv struct ArrangementPeak {
  events : PeakWindow[Double]
  work : PeakWindow[Double]
}

///|
/// Uses of each section in one window; infinite once a count saturates.
fn section_copies(
  section_names : ReadOnlyArray[String],
  counts : ArrayView[Int32],
) -> Map[String, Double] {
  let copies : Map[String, Double] = Map([])
  for i, count in counts {
    if count > 0 {
      let uses = if count < COST_LIMIT { count.to_double() } else { 1.0 / 0.0 }
      copies.update(section_names[i], prev => Some(prev.unwrap_or(0.0) + uses))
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
      let uses = if count < COST_LIMIT { count.to_double() } else { 1.0 / 0.0 }
      fixed += repeated_cost(uses, parts[i].fixed)
    }
  }
  fixed + most_together(together, counts, i => parts[i].share)
}

///|
/// Count placements on the same windows as the compiler. All uses of a
/// section share its rate and layers, including resized fills.
fn exact_arrangement_peak(
  spans : Array[@time.Span],
  section_names : ReadOnlyArray[String],
  costs : Map[String, SectionCost],
  duration : @time.Rational,
  repeating : Bool,
  window_span : @time.Rational,
  last_start? : @time.Rational,
) -> ArrangementPeak raise SongProblem {
  let together = sounding_together(spans)
  let part_events = Array::makei(section_names.length(), i => {
    costs[section_names[i]].events
  })
  let part_work = Array::makei(section_names.length(), i => {
    costs[section_names[i]].work
  })
  let mut events = PeakWindow::empty(0.0)
  let mut work = PeakWindow::empty(0.0)
  arrangement_windows(spans, duration, repeating, window_span, last_start?, (
    at,
    counts,
  ) => {
    let spend = window_spend(part_events, counts, together)
    events = events.record(spend, at, counts)
    let spend = window_spend(part_work, counts, together)
    work = work.record(spend, at, counts)
  })
  { events, work, }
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
  culprit_source : (@score.CostCulprit, String?) -> BudgetSource?,
  step_root? : CostStepNode,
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
      culprit_source,
      step_root?,
      section=name,
      window~,
      anchors?,
    )
    peak = {
      depth: Spending::nearer(
        peak.depth,
        Spending::of(
          QueryDepth,
          cost.depth.to_double(),
          PLAYBACK_DEPTH_LIMIT.to_double(),
          blame,
        ),
      ),
      precision: Spending::nearer(
        peak.precision,
        Spending::of(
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
  section_names : ReadOnlyArray[String],
  culprit_source : (@score.CostCulprit, String?) -> BudgetSource?,
  costs : Map[String, SectionCost],
  peak : PeakWindow[Double],
  budget : PlaybackBudget,
  anchors? : @score.SourceAnchors,
) -> ReadOnlyArray[BudgetShare] {
  let shares : Array[BudgetShare] = []
  for name, count in section_copies(section_names, peak.active[:]) {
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
        culprit_source~,
        scale=count,
        section=name,
        anchors?,
      )
    }
  }
  top_heaviest(shares)
}

///|
/// The finest grid that placing a part in the song needs.
priv struct PlacementGrid {
  grid : Int64
  section : String
  span : @time.Span
}

///|
fn PlacementGrid::to_spending(self : PlacementGrid) -> Spending {
  Spending::of(TimePrecision, self.grid.to_double(), playback_magnitude_limit, (
    _,
    usage,
  ) => {
    heaviest: single_share(usage, Some(Section(name=self.section))),
    steps: [],
    window: Some(self.span),
  })
}

///|
/// Each occurrence has a local precision budget. Only simultaneous
/// work and events are summed across the arrangement.
priv struct SectionCosts {
  by_name : Map[String, SectionCost]
  peak : StructuralPeak
  placement : PlacementGrid?
  spans : Array[@time.Span]
  section_names : ReadOnlyArray[String]
  culprit_source : (@score.CostCulprit, String?) -> BudgetSource?
  step_roots : Map[String?, CostStepNode]?
  anchors : @score.SourceAnchors?
}

///|
fn measure_sections(
  song : @timeline.Timeline[@score.PatternExpr],
  section_names : ReadOnlyArray[String],
  repeating : Bool,
  width : Double,
  culprit_source : (@score.CostCulprit, String?) -> BudgetSource?,
  step_roots? : Map[String?, CostStepNode],
  anchors? : @score.SourceAnchors,
) -> SectionCosts raise SongProblem {
  let occurrences = song.occurrences()
  let spans = occurrences.map(o => o.span)
  let repeat_den = if repeating { song.duration().denominator } else { 1L }
  // Validate placement precision throughout the score, including later parts.
  let mut placement : PlacementGrid? = None
  for i, span in spans {
    let section = section_names[i]
    let grid = placement_grid(
      span.start.denominator,
      span.end.denominator,
      repeat_den,
      section~,
    )
    if !(placement is Some(finest) && grid <= finest.grid) {
      placement = Some({ grid, section, span, })
    }
  }
  let by_name : Map[String, SectionCost] = Map([])
  let mut peak : StructuralPeak = { depth: None, precision: None, }
  for i, span in spans {
    let name = section_names[i]
    if !by_name.contains(name) {
      let (cost, next) = measure_section(
        occurrences[i].section,
        name,
        span,
        width,
        peak,
        culprit_source,
        step_root?=step_roots.bind(roots => roots.get(Some(name))),
        anchors?,
      )
      by_name[name] = cost
      peak = next
    }
  }
  {
    by_name,
    peak,
    placement,
    spans,
    section_names,
    culprit_source,
    step_roots,
    anchors,
  }
}

///|
fn SectionCosts::sum(
  self : SectionCosts,
  duration : @time.Rational,
  repeating : Bool,
  span : @time.Rational,
) -> Array[Spending] raise SongProblem {
  let { events, work, } = exact_arrangement_peak(
    self.spans,
    self.section_names,
    self.by_name,
    duration,
    repeating,
    span,
  )
  fn blame(peak : PeakWindow[Double]) -> Blamer {
    (budget, usage) => {
      steps: match self.step_roots {
        Some(roots) =>
          arrangement_cost_steps(
            roots,
            self.section_names,
            budget,
            usage,
            span.to_double(),
            peak.active[:],
            anchors?=self.anchors,
          )
        None => []
      },
      heaviest: arrangement_shares(
        self.section_names,
        self.culprit_source,
        self.by_name,
        peak,
        budget,
        anchors?=self.anchors,
      ),
      window: Some(peak_cycle_window(self.spans, peak.active[:], peak.at, span)),
    }
  }
  [
    Spending::of(
      EventsPerBlock,
      events.value,
      MAX_EVENTS_PER_QUERY.to_double(),
      blame(events),
    ),
    Spending::of(QueryWork, work.value, PLAYBACK_WORK_LIMIT, blame(work)),
  ]
}
