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
priv struct ExceededCandidate[P] {
  ratio : Double
  detail : BudgetExceeded
  context : P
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
    QueryCalls | EmittedRows | BlockReads | QueryPasses => None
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
fn overage_ratio(detail : BudgetExceeded) -> Double {
  match detail.usage {
    Measured(used) =>
      if detail.limit > 0.0 {
        used / detail.limit
      } else {
        1.0 / 0.0
      }
    Overflow => 1.0 / 0.0
  }
}

///|
fn[P] pick_worse(
  current : ExceededCandidate[P]?,
  candidate : BudgetExceeded,
  context : P,
) -> ExceededCandidate[P]? {
  let ratio = overage_ratio(candidate)
  match current {
    None => Some({ ratio, detail: candidate, context, })
    Some(best) =>
      if ratio > best.ratio {
        Some({ ratio, detail: candidate, context, })
      } else {
        current
      }
  }
}

///|
fn resolve_culprit(
  culprit : @pattern.CostCulprit,
  layers : LayerIndex,
  section? : String,
) -> BudgetSource? {
  match culprit {
    Reference(id) =>
      match layers.binding_names.get(id.value()) {
        Some(name) => Some(Layer(section~, name~))
        None => section.map(name => Section(name~))
      }
    StackBranch(stack_id, index) =>
      if layers.user_stacks.contains(stack_id.value()) {
        Some(StackBranch(section~, index~))
      } else {
        section.map(name => Section(name~))
      }
  }
}

///|
/// Append attributed shares for one `ScoreDoc` (scaled by `scale`) to `out`,
/// falling back to `Section(section)` when no finer culprit is available.
fn append_doc_shares(
  out : Array[BudgetShare],
  doc : ScoreDoc,
  layers : LayerIndex,
  budget : PlaybackBudget,
  width : Double,
  fallback_usage : BudgetUsage,
  scale~ : Double = 1.0,
  section? : String,
) -> Unit {
  let mut attributed = false
  if query_metric_for_budget(budget) is Some(metric) {
    for (culprit, value) in doc.cost_shares(metric, width) {
      let used = scale * value
      if used > 0.0 &&
        resolve_culprit(culprit, layers, section?) is Some(source) {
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
fn doc_shares(
  doc : ScoreDoc,
  layers : LayerIndex,
  budget : PlaybackBudget,
  width : Double,
  usage : BudgetUsage,
  section? : String,
) -> ReadOnlyArray[BudgetShare] {
  let shares : Array[BudgetShare] = []
  append_doc_shares(shares, doc, layers, budget, width, usage, section?)
  top_heaviest(shares)
}

///|
fn[P] check_bound(
  current : ExceededCandidate[P]?,
  budget : PlaybackBudget,
  used : Double,
  limit : Double,
  context : P,
  source? : BudgetSource,
) -> ExceededCandidate[P]? {
  if !(used <= limit) {
    let usage = BudgetUsage::from_double(used)
    pick_worse(
      current,
      BudgetExceeded(
        budget~,
        usage~,
        limit~,
        heaviest=single_share(usage, source),
      ),
      context,
    )
  } else {
    current
  }
}

///|
/// Return the worst exceeded bound for one query (ignoring event count),
/// or `None` when work, call depth, and exact-time growth all fit.
fn query_excess(
  cost : @pattern.QueryCost,
  section? : String,
  work_limit~ : Double,
  time_scale~ : Double = 1.0,
) -> BudgetExceeded? {
  let source = section.map(name => BudgetSource::Section(name~))
  (None
  |> check_bound(QueryWork, cost.work, work_limit, (), source?)
  |> check_bound(
    QueryDepth,
    cost.depth.to_double(),
    PLAYBACK_DEPTH_LIMIT.to_double(),
    (),
    source?,
  )
  |> check_bound(
    TimePrecision,
    cost.magnitude * time_scale,
    playback_magnitude_limit,
    (),
    source?,
  )).map(c => c.detail)
}

///|
fn with_doc_attribution(
  detail : BudgetExceeded,
  doc : ScoreDoc,
  layers : LayerIndex,
  width : Double,
  section? : String,
  window? : CycleWindow,
) -> BudgetExceeded {
  {
    ..detail,
    window: match window {
      Some(_) => window
      None => detail.window
    },
    heaviest: doc_shares(
      doc,
      layers,
      detail.budget,
      width,
      detail.usage,
      section?,
    ),
  }
}

///|
/// Check whether `doc` can be lowered without exponential expansion or
/// excessive recursion depth. Evaluated at zero query width so dense-in-time
/// patterns remain parseable while DAGs that expand entries exponentially
/// (such as `let b = a + a; ...`) or nest too deeply are rejected before
/// lowering. Only a live query has to fit the audio callback's deadline.
fn check_doc_lowerable(
  doc : ScoreDoc,
  layers : LayerIndex,
) -> Unit raise SourceProblem {
  if query_excess(doc.query_cost(0.0), work_limit=CAPTURE_WORK_LIMIT)
    is Some(detail) {
    raise OverLimit(
      PlaybackBudget(with_doc_attribution(detail, doc, layers, 0.0)),
    )
  }
}

///|
fn live_query_excess(
  cost : @pattern.QueryCost,
  section? : String,
) -> BudgetExceeded? {
  let source = section.map(name => BudgetSource::Section(name~))
  (None
  |> check_bound(
    EventsPerBlock,
    cost.events,
    MAX_EVENTS_PER_QUERY.to_double(),
    (),
    source?,
  )
  |> check_bound(QueryWork, cost.work, PLAYBACK_WORK_LIMIT, (), source?)
  |> check_bound(
    QueryDepth,
    cost.depth.to_double(),
    PLAYBACK_DEPTH_LIMIT.to_double(),
    (),
    source?,
  )
  |> check_bound(
    TimePrecision,
    cost.magnitude,
    playback_magnitude_limit,
    (),
    source?,
  )).map(c => c.detail)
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
fn PlaySource::admit(
  self : PlaySource,
  window : @pattern.QueryWindow,
) -> Unit raise SourceProblem {
  self.info.check_playback_layout()
  self.check_window(window.span())
  if self.lower(doc => doc.lower_tracked()) is Pattern(snapshot) &&
    !snapshot.can_loop() {
    raise OverLimit(EntryPeriod)
  }
}

///|
/// Bound the work of one live playback query.
fn PlaySource::check_window(
  self : PlaySource,
  span : @time.Rational,
) -> Unit raise SourceProblem {
  let width = span.to_double()
  match self.body {
    Pattern(doc) =>
      if live_query_excess(doc.query_cost(width)) is Some(detail) {
        raise OverLimit(
          PlaybackBudget(with_doc_attribution(detail, doc, self.layers, width)),
        )
      }
    Arrangement(song, repeating) =>
      admit_arrangement(song, self.info.outline, self.layers, repeating, span)
  }
}

///|
priv struct LayerCost {
  doc : ScoreDoc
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
  doc : ScoreDoc
  width : Double
  section : String
  window : CycleWindow
}

///|
priv struct ArrangementPeak {
  events : PeakWindow[Double]
  work : PeakWindow[Double]
}

///|
fn section_copies(
  parts : Array[PartOutline],
  counts : ArrayView[Int32],
) -> Map[String, Int64] {
  let copies : Map[String, Int64] = Map([])
  for i, count in counts {
    if count > 0 {
      let name = parts[i].section
      copies.update(name, prev => Some(prev.unwrap_or(0L) + count.to_int64()))
    }
  }
  copies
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
        let mult = count.to_double()
        continue ev + mult * cost.events, wk + mult * cost.work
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
      BudgetExceeded(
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
/// and `TimePrecision`) into `worst_structural`. Additive budgets
/// (`EventsPerBlock` and `QueryWork`) are checked after sweeping the full
/// arrangement so a single section cannot mask a heavier simultaneous overlap.
fn measure_section(
  section : @song.Section[ScoreDoc],
  name : String,
  window : CycleWindow,
  width : Double,
  worst_structural : ExceededCandidate[StructuralContext]?,
) -> (SectionCost, ExceededCandidate[StructuralContext]?) {
  let rate = section.rate().factor()
  let growth = rate.num.max(rate.den).to_double()
  let local_width = width * rate.to_double()
  let source = BudgetSource::Section(name~)
  let mut events = 0.0
  let mut work = 0.0
  let mut worst = worst_structural
  let layer_costs : Array[LayerCost] = []
  for layer in section.layers() {
    let doc = layer.content()
    let cost = doc.query_cost(local_width)
    let ctx : StructuralContext = {
      doc,
      width: local_width,
      section: name,
      window,
    }
    worst = worst
      |> check_bound(
        QueryDepth,
        cost.depth.to_double(),
        PLAYBACK_DEPTH_LIMIT.to_double(),
        ctx,
        source~,
      )
      |> check_bound(
        TimePrecision,
        cost.magnitude * growth,
        playback_magnitude_limit,
        ctx,
        source~,
      )
    events += cost.events
    work += cost.work
    layer_costs.push({ doc, events: cost.events, work: cost.work, })
  }
  ({ events, work, width: local_width, layers: layer_costs, }, worst)
}

///|
fn arrangement_shares(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  layers : LayerIndex,
  peak : PeakWindow[Double],
  budget : PlaybackBudget,
) -> ReadOnlyArray[BudgetShare] {
  let shares : Array[BudgetShare] = []
  for name, count in section_copies(parts, peak.active[:]) {
    let section = costs[name]
    let mult = count.to_double()
    for layer in section.layers {
      let weight = match budget {
        EventsPerBlock => layer.events
        _ => layer.work
      }
      append_doc_shares(
        shares,
        layer.doc,
        layers,
        budget,
        section.width,
        BudgetUsage::from_double(mult * weight),
        scale=mult,
        section=name,
      )
    }
  }
  top_heaviest(shares)
}

///|
/// Each occurrence has a local precision budget. Only simultaneous
/// work and events are summed across the arrangement.
fn admit_arrangement(
  song : @song.Song[ScoreDoc],
  outline : Array[PartOutline],
  layers : LayerIndex,
  repeating : Bool,
  window_span : @time.Rational,
) -> Unit raise SourceProblem {
  let occurrences = song.occurrences()
  let costs : Map[String, SectionCost] = Map([])
  let duration = song.duration()
  let repeat_den = if repeating { duration.den } else { 1L }
  let width = window_span.to_double()
  // Validate placement precision throughout the score, including later parts.
  for part in outline {
    ignore(
      placement_grid(
        part.span.begin.den,
        part.span.end_.den,
        repeat_den,
        section=part.section,
      ),
    )
  }
  let mut worst_structural : ExceededCandidate[StructuralContext]? = None
  for i, part in outline {
    let name = part.section
    if !costs.contains(name) {
      let section_window = CycleWindow(
        start=part.span.begin,
        end=part.span.end_,
      )
      let (section_cost, next_worst) = measure_section(
        occurrences[i].section(),
        name,
        section_window,
        width,
        worst_structural,
      )
      costs[name] = section_cost
      worst_structural = next_worst
    }
  }
  if worst_structural is Some({ detail, context, .. }) {
    raise OverLimit(
      PlaybackBudget(
        with_doc_attribution(
          detail,
          context.doc,
          layers,
          context.width,
          section=context.section,
          window=context.window,
        ),
      ),
    )
  }
  let peak = exact_arrangement_peak(
    outline, costs, duration, repeating, window_span,
  )
  let worst = None
    |> check_bound(
      EventsPerBlock,
      peak.events.value,
      MAX_EVENTS_PER_QUERY.to_double(),
      peak.events,
    )
    |> check_bound(QueryWork, peak.work.value, PLAYBACK_WORK_LIMIT, peak.work)
  if worst is Some({ detail, context: winning_peak, .. }) {
    let spans = outline.map(p => p.span)
    let window = peak_cycle_window(
      spans,
      winning_peak.active[:],
      winning_peak.at,
      window_span,
    )
    let heaviest = arrangement_shares(
      outline,
      costs,
      layers,
      winning_peak,
      detail.budget,
    )
    raise OverLimit(
      PlaybackBudget({ ..detail, window: Some(window), heaviest, }),
    )
  }
}
