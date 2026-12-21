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
    EmittedRows | BlockReadBudget | QueryPasses => None
  }
}

///|
fn single_share(
  usage : BudgetUsage,
  source : BudgetSource?,
) -> ReadOnlyArray[BudgetShare] {
  match source {
    None => []
    Some(source) => {
      let used = match usage {
        Measured(value) => value
        Overflow => 0.0
      }
      [BudgetShare(source~, used~)]
    }
  }
}

///|
fn source_sort_key(source : BudgetSource) -> (String, String, Int32) {
  match source {
    Section(name~) => (name, "", 0)
    Layer(section~, name~) => (section.unwrap_or(""), name, 1)
    StackBranch(section~, index~) => (section.unwrap_or(""), "", index)
    PoolFollowers(pool~) => ("", pool, 2)
  }
}

///|
fn top_heaviest(
  shares : Array[BudgetShare],
  max_count~ : Int32 = MAX_HEAVIEST_SHARES,
) -> ReadOnlyArray[BudgetShare] {
  let merged : Map[BudgetSource, Double] = Map([])
  for share in shares {
    merged[share.source] = merged.get(share.source).unwrap_or(0.0) + share.used
  }
  let ranked : Array[BudgetShare] = []
  for source, used in merged {
    if used > 0.0 {
      ranked.push(BudgetShare(source~, used~))
    }
  }
  ranked.sort_by((a, b) => {
    let cmp = b.used.compare(a.used)
    if cmp != 0 {
      cmp
    } else {
      let (as_, an, ai) = source_sort_key(a.source)
      let (bs, bn, bi) = source_sort_key(b.source)
      let s_cmp = as_.compare(bs)
      if s_cmp != 0 {
        s_cmp
      } else {
        let n_cmp = an.compare(bn)
        if n_cmp != 0 {
          n_cmp
        } else {
          ai.compare(bi)
        }
      }
    }
  })
  let count = ranked.length().min(max_count)
  ReadOnlyArray::from_array(ranked[:count])
}

///|
fn detail_ratio(detail : BudgetExceeded) -> Double {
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
  let ratio = detail_ratio(candidate)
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
    Some(Reference(id)) =>
      match layers.binding_names.get(id.value()) {
        Some(name) => Some(Layer(section~, name~))
        None => section.map(name => Section(name~))
      }
    Some(StackBranch(stack_id, index)) =>
      if layers.user_stacks.contains(stack_id.value()) {
        Some(StackBranch(section~, index~))
      } else {
        section.map(name => Section(name~))
      }
    None => section.map(name => Section(name~))
  }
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
fn with_source(
  detail : BudgetExceeded,
  source : BudgetSource?,
) -> BudgetExceeded {
  BudgetExceeded(
    budget=detail.budget,
    usage=detail.usage,
    limit=detail.limit,
    window?=detail.window,
    heaviest=single_share(detail.usage, source),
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
    let source = culprit_source(doc, layers, detail.budget, 0.0)
    raise OverLimit(PlaybackBudget(with_source(detail, source)))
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
        let source = culprit_source(doc, self.layers, detail.budget, width)
        raise OverLimit(PlaybackBudget(with_source(detail, source)))
      }
    Arrangement(song, repeating) =>
      admit_arrangement(song, self.info.outline, self.layers, repeating, span)
  }
}

///|
priv struct SectionCost {
  events : Double
  calls : Double
  width : Double
  heaviest_doc : ScoreDoc?
}

///|
priv struct PeakUsage {
  total : Double
  at : @time.Rational
  active : FixedArray[Int32]
}

///|
priv struct ArrangementPeak {
  events : PeakUsage
  calls : PeakUsage
}

///|
fn empty_peak_usage() -> PeakUsage {
  { total: 0.0, at: @time.Rational::from_int(0), active: [], }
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
  let mut events = empty_peak_usage()
  let mut calls = empty_peak_usage()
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
      if window_events > events.total {
        events = {
          total: window_events,
          at,
          active: FixedArray::makei(counts.length(), i => counts[i]),
        }
      }
      if window_calls > calls.total {
        calls = {
          total: window_calls,
          at,
          active: FixedArray::makei(counts.length(), i => counts[i]),
        }
      }
    },
  )
  { events, calls, }
}

///|
fn magnitude_limit_error(
  used? : Double,
  section? : String,
  source? : BudgetSource,
) -> SourceProblem {
  let usage = match used {
    Some(value) if !value.is_nan() => Measured(value)
    _ => Overflow
  }
  let target = match source {
    Some(_) => source
    None => section.map(name => Section(name~))
  }
  OverLimit(
    PlaybackBudget(
      BudgetExceeded(
        budget=TimePrecision,
        usage~,
        limit=playback_magnitude_limit,
        heaviest=single_share(usage, target),
      ),
    ),
  )
}

///|
fn admit_section(
  section : @song.Section[ScoreDoc],
  name : String,
  width : Double,
  layers : LayerIndex,
) -> SectionCost raise SourceProblem {
  let rate = section.rate().factor()
  let growth = rate.num.max(rate.den).to_double()
  let local_width = width * rate.to_double()
  let mut events = 0.0
  let mut calls = 0.0
  let mut heaviest = 0.0
  let mut heaviest_doc = None
  for layer in section.layers() {
    let doc = layer.content()
    let cost = doc.query_cost(local_width)
    if live_query_excess(cost, section=name) is Some(detail) {
      let source = culprit_source(
        doc,
        layers,
        detail.budget,
        local_width,
        section=name,
      )
      raise OverLimit(PlaybackBudget(with_source(detail, source)))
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
    if heaviest_doc is None || cost.work > heaviest {
      heaviest = cost.work
      heaviest_doc = Some(doc)
    }
  }
  { events, calls, heaviest_doc, width: local_width, }
}

///|
fn arrangement_shares(
  parts : Array[PartOutline],
  costs : Map[String, SectionCost],
  layers : LayerIndex,
  peak : PeakUsage,
  budget : PlaybackBudget,
) -> ReadOnlyArray[BudgetShare] {
  let copies : Map[String, Int64] = Map([])
  for i, count in peak.active {
    if count > 0 {
      let name = parts[i].section
      copies[name] = copies.get(name).unwrap_or(0L) + count.to_int64()
    }
  }
  let shares : Array[BudgetShare] = []
  for name, count in copies {
    let section = costs[name]
    let weight = match budget {
      EventsPerBlock => section.events
      _ => section.calls
    }
    let used = count.to_double() * weight
    let source = match section.heaviest_doc {
      Some(doc) =>
        culprit_source(doc, layers, budget, section.width, section=name).unwrap_or(
          Section(name~),
        )
      None => Section(name~)
    }
    shares.push(BudgetShare(source~, used~))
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
      costs[name] = admit_section(occurrences[i].section(), name, width, layers)
    }
  }
  if window_span.num == 0L {
    return
  }
  let peak = exact_arrangement_peak(
    outline, costs, duration, repeating, window_span,
  )
  let worst = live_events_bound(peak.events.total)
  if check_bound(worst, QueryCalls, peak.calls.total, PLAYBACK_WORK_LIMIT)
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
