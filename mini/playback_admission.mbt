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
priv struct ExceededCandidate {
  ratio : Double
  detail : BudgetExceeded
}

///|
fn query_metric_for_budget(
  budget : PlaybackBudget,
) -> @pattern.QueryCostMetric? {
  match budget {
    EventsPerBlock => Some(Events)
    QueryCalls => Some(Work)
    QueryDepth => Some(Depth)
    TimePrecision => Some(Magnitude)
    EmittedRows | BlockReads | QueryPasses => None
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
fn merge_usage(left : BudgetUsage, right : BudgetUsage) -> BudgetUsage {
  match (left, right) {
    (Overflow, _) | (_, Overflow) => Overflow
    (Measured(a), Measured(b)) => Measured(a + b)
  }
}

///|
fn compare_usage_desc(a : BudgetUsage, b : BudgetUsage) -> Int32 {
  match (a, b) {
    (Overflow, Overflow) => 0
    (Overflow, Measured(_)) => -1
    (Measured(_), Overflow) => 1
    (Measured(left), Measured(right)) => right.compare(left)
  }
}

///|
fn top_heaviest(
  shares : Array[BudgetShare],
  max_count~ : Int32 = MAX_HEAVIEST_SHARES,
) -> ReadOnlyArray[BudgetShare] {
  let merged : Map[BudgetSource, BudgetUsage] = Map([])
  for share in shares {
    merged[share.source] = match merged.get(share.source) {
      Some(existing) => merge_usage(existing, share.usage)
      None => share.usage
    }
  }
  let ranked : Array[BudgetShare] = []
  for source, usage in merged {
    match usage {
      Overflow => ranked.push(BudgetShare(source~, usage~))
      Measured(used) if used > 0.0 => ranked.push(BudgetShare(source~, usage~))
      Measured(_) => ()
    }
  }
  ranked.sort_by((a, b) => {
    let cmp = compare_usage_desc(a.usage, b.usage)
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
fn pick_worse(
  current : ExceededCandidate?,
  candidate : BudgetExceeded,
) -> ExceededCandidate? {
  let ratio = overage_ratio(candidate)
  match current {
    None => Some({ ratio, detail: candidate, })
    Some(best) =>
      if ratio > best.ratio {
        Some({ ratio, detail: candidate, })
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
fn culprit_source(
  doc : ScoreDoc,
  layers : LayerIndex,
  budget : PlaybackBudget,
  width : Double,
  section? : String,
) -> BudgetSource? {
  guard query_metric_for_budget(budget) is Some(metric) else {
    return section.map(name => Section(name~))
  }
  match doc.cost_culprit(metric, width) {
    Some(culprit) => resolve_culprit(culprit, layers, section?)
    None => section.map(name => Section(name~))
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
  if query_metric_for_budget(budget) is Some(metric) {
    let raw = doc.cost_shares(metric, width)
    if !raw.is_empty() {
      let shares : Array[BudgetShare] = []
      for entry in raw {
        let (culprit, used) = entry
        if used > 0.0 &&
          resolve_culprit(culprit, layers, section?) is Some(source) {
          shares.push(BudgetShare(source~, usage=Measured(used)))
        }
      }
      let ranked = top_heaviest(shares)
      if !ranked.is_empty() {
        return ranked
      }
    }
  }
  single_share(usage, culprit_source(doc, layers, budget, width, section?))
}

///|
fn check_bound(
  current : ExceededCandidate?,
  budget : PlaybackBudget,
  used : Double,
  limit : Double,
  source? : BudgetSource,
) -> ExceededCandidate? {
  if !(used <= limit) {
    let usage = if used.is_nan() { Overflow } else { Measured(used) }
    pick_worse(
      current,
      BudgetExceeded(
        budget~,
        usage~,
        limit~,
        heaviest=single_share(usage, source),
      ),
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
  let bounds : ReadOnlyArray[(PlaybackBudget, Double, Double)] = [
    (QueryCalls, cost.work, work_limit),
    (QueryDepth, cost.depth.to_double(), PLAYBACK_DEPTH_LIMIT.to_double()),
    (TimePrecision, cost.magnitude * time_scale, playback_magnitude_limit),
  ]
  let worst = for entry in bounds; worst = None {
    let (budget, used, limit) = entry
    continue check_bound(worst, budget, used, limit, source?)
  } nobreak {
    worst
  }
  worst.map(c => c.detail)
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
  BudgetExceeded(
    budget=detail.budget,
    usage=detail.usage,
    limit=detail.limit,
    window?=match window {
      Some(_) => window
      None => detail.window
    },
    heaviest=doc_shares(
      doc,
      layers,
      detail.budget,
      width,
      detail.usage,
      section?,
    ),
  )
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
fn live_events_bound(
  count : Double,
  source? : BudgetSource,
) -> ExceededCandidate? {
  check_bound(
    None,
    EventsPerBlock,
    count,
    MAX_EVENTS_PER_QUERY.to_double(),
    source?,
  )
}

///|
fn live_query_excess(
  cost : @pattern.QueryCost,
  section? : String,
) -> BudgetExceeded? {
  let source = section.map(name => BudgetSource::Section(name~))
  let worst = live_events_bound(cost.events, source?)
  match query_excess(cost, section?, work_limit=PLAYBACK_WORK_LIMIT) {
    Some(detail) => pick_worse(worst, detail).map(c => c.detail)
    None => worst.map(c => c.detail)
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
  calls : Double
}

///|
priv struct SectionCost {
  events : Double
  calls : Double
  width : Double
  layers : Array[LayerCost]
}

///|
priv struct ArrangementPeak {
  events : PeakWindow[Double]
  calls : PeakWindow[Double]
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
  let mut calls = PeakWindow::empty(0.0)
  arrangement_windows(
    parts.map(p => p.span),
    duration,
    repeating,
    window_span,
    last_start?,
    (at, counts) => {
      let copies : Map[String, Int64] = Map([])
      for i, count in counts {
        if count > 0 {
          let name = parts[i].section
          copies[name] = copies.get(name).unwrap_or(0L) + count.to_int64()
        }
      }
      let (window_events, window_calls) = for
        name, count in copies
        ev = 0.0, cl = 0.0 {
        let cost = costs[name]
        let mult = count.to_double()
        continue ev + mult * cost.events, cl + mult * cost.calls
      } nobreak {
        (ev, cl)
      }
      events = events.record(window_events, at, counts)
      calls = calls.record(window_calls, at, counts)
    },
  )
  { events, calls, }
}

///|
fn magnitude_limit_error(
  used? : Double,
  source? : BudgetSource,
) -> SourceProblem {
  let usage = match used {
    Some(value) if !value.is_nan() => Measured(value)
    _ => Overflow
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
fn admit_section(
  section : @song.Section[ScoreDoc],
  name : String,
  window : CycleWindow,
  width : Double,
  layers : LayerIndex,
) -> SectionCost raise SourceProblem {
  let rate = section.rate().factor()
  let growth = rate.num.max(rate.den).to_double()
  let local_width = width * rate.to_double()
  let mut events = 0.0
  let mut calls = 0.0
  let layer_costs : Array[LayerCost] = []
  for layer in section.layers() {
    let doc = layer.content()
    let cost = doc.query_cost(local_width)
    if live_query_excess(cost, section=name) is Some(detail) {
      raise OverLimit(
        PlaybackBudget(
          with_doc_attribution(
            detail,
            doc,
            layers,
            local_width,
            section=name,
            window~,
          ),
        ),
      )
    }
    let magnitude = cost.magnitude * growth
    guard magnitude <= playback_magnitude_limit else {
      raise magnitude_limit_error(
        used=magnitude,
        source?=culprit_source(
          doc,
          layers,
          TimePrecision,
          local_width,
          section=name,
        ),
      )
    }
    events += cost.events
    calls += cost.work
    layer_costs.push({ doc, events: cost.events, calls: cost.work, })
  }
  { events, calls, width: local_width, layers: layer_costs, }
}

///|
fn arrangement_shares(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  layers : LayerIndex,
  peak : PeakWindow[Double],
  budget : PlaybackBudget,
) -> ReadOnlyArray[BudgetShare] {
  let copies : Map[String, Int64] = Map([])
  for i, count in peak.active {
    if count > 0 {
      let name = parts[i].section
      copies[name] = copies.get(name).unwrap_or(0L) + count.to_int64()
    }
  }
  let metric = query_metric_for_budget(budget)
  let shares : Array[BudgetShare] = []
  for name, count in copies {
    let section = costs[name]
    let mult = count.to_double()
    for layer in section.layers {
      let mut attributed = false
      if metric is Some(metric) {
        let raw = layer.doc.cost_shares(metric, section.width)
        for entry in raw {
          let (culprit, value) = entry
          let used = mult * value
          if used > 0.0 &&
            resolve_culprit(culprit, layers, section=name) is Some(source) {
            shares.push(BudgetShare(source~, usage=Measured(used)))
            attributed = true
          }
        }
      }
      if !attributed {
        let weight = match budget {
          EventsPerBlock => layer.events
          _ => layer.calls
        }
        let used = mult * weight
        if used > 0.0 {
          let source = culprit_source(
            layer.doc,
            layers,
            budget,
            section.width,
            section=name,
          ).unwrap_or(Section(name~))
          shares.push(BudgetShare(source~, usage=Measured(used)))
        }
      }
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
  for i, part in outline {
    let name = part.section
    if !costs.contains(name) {
      let section_window = CycleWindow(
        start=part.span.begin,
        end=part.span.end_,
      )
      costs[name] = admit_section(
        occurrences[i].section(),
        name,
        section_window,
        width,
        layers,
      )
    }
  }
  if window_span.num == 0L {
    return
  }
  let peak = exact_arrangement_peak(
    outline, costs, duration, repeating, window_span,
  )
  let worst = live_events_bound(peak.events.value)
  if check_bound(worst, QueryCalls, peak.calls.value, PLAYBACK_WORK_LIMIT)
    is Some({ detail, .. }) {
    let winning_peak = match detail.budget {
      EventsPerBlock => peak.events
      _ => peak.calls
    }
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
      PlaybackBudget(
        BudgetExceeded(
          budget=detail.budget,
          usage=detail.usage,
          limit=detail.limit,
          window~,
          heaviest~,
        ),
      ),
    )
  }
}
