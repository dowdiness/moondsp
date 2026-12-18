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
/// Use the compiled clock's growth bound for document checks and diagnostics.
/// Growth alone cannot bound an absolute rational numerator as time advances.
/// ClockPath also checks the phase grid for each compiled path.
let playback_magnitude_limit : Double = SCORE_GROWTH.to_double()

///|
fn detail_ratio(detail : ExpansionDetail) -> Double {
  match detail.measured {
    Some(measured) =>
      if detail.limit > 0.0 {
        measured / detail.limit
      } else {
        1.0 / 0.0
      }
    None => 1.0 / 0.0
  }
}

///|
fn pick_worse(
  current : (Double, ExpansionDetail)?,
  candidate : ExpansionDetail,
) -> (Double, ExpansionDetail)? {
  let ratio = detail_ratio(candidate)
  match current {
    None => Some((ratio, candidate))
    Some((best_ratio, _)) =>
      if ratio > best_ratio {
        Some((ratio, candidate))
      } else {
        current
      }
  }
}

///|
fn culprit_layer(
  doc : ScoreDoc,
  layers : LayerIndex,
  metric : @pattern.QueryCostMetric,
  width : Double,
) -> String? {
  match doc.cost_culprit(metric, width) {
    Some(Reference(id)) => layers.binding_names.get(id.value())
    Some(StackBranch(stack_id, index)) =>
      if layers.user_stacks.contains(stack_id.value()) {
        Some("#\{index}")
      } else {
        None
      }
    None => None
  }
}

///|
fn check_bound(
  current : (Double, ExpansionDetail)?,
  metric : ExpansionMetric,
  measured : Double,
  limit : Double,
  section : String?,
  layer~ : String? = None,
) -> (Double, ExpansionDetail)? {
  if !(measured <= limit) {
    let measured_opt = if measured.is_nan() { None } else { Some(measured) }
    pick_worse(current, {
      metric,
      measured: measured_opt,
      limit,
      section,
      layer,
    })
  } else {
    current
  }
}

///|
/// Return the worst exceeded bound for one query (ignoring event count),
/// or `None` when work, call depth, and exact-time growth all fit.
fn query_excess(
  cost : @pattern.QueryCost,
  section~ : String? = None,
  work_limit~ : Double,
  time_scale~ : Double = 1.0,
) -> ExpansionDetail? {
  let mut worst : (Double, ExpansionDetail)? = None
  worst = check_bound(worst, Work, cost.work, work_limit, section)
  worst = check_bound(
    worst,
    Depth,
    cost.depth.to_double(),
    PLAYBACK_DEPTH_LIMIT.to_double(),
    section,
  )
  worst = check_bound(
    worst,
    Magnitude,
    cost.magnitude * time_scale,
    playback_magnitude_limit,
    section,
  )
  worst.map(pair => pair.1)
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
    let layer = culprit_layer(doc, layers, detail.metric, 0.0)
    raise OverLimit(PatternExpansion({ ..detail, layer, }))
  }
}

///|
/// Live playback has a fixed onset buffer. Recording uses growable buffers
/// and only bounds the total query work, which includes all returned events.
priv enum QueryBudget {
  Live
  Recording(until~ : @time.Rational)
}

///|
fn QueryBudget::work(self : QueryBudget) -> Double {
  match self {
    Live => PLAYBACK_WORK_LIMIT
    Recording(..) => CAPTURE_WORK_LIMIT
  }
}

///|
fn QueryBudget::events(
  self : QueryBudget,
  count : Double,
  section : String?,
) -> (Double, ExpansionDetail)? {
  match self {
    Live =>
      check_bound(
        None,
        Events,
        count,
        MAX_EVENTS_PER_QUERY.to_double(),
        section,
      )
    Recording(..) => None
  }
}

///|
fn QueryBudget::excess(
  self : QueryBudget,
  cost : @pattern.QueryCost,
  section~ : String? = None,
) -> ExpansionDetail? {
  let worst = self.events(cost.events, section)
  match query_excess(cost, section~, work_limit=self.work()) {
    Some(detail) => pick_worse(worst, detail).map(pair => pair.1)
    None => worst.map(pair => pair.1)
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
  self.check_window(window.span(), Live)
  if self.lower(doc => doc.lower_tracked()) is Pattern(snapshot) &&
    !snapshot.can_loop() {
    raise OverLimit(EntryPeriod)
  }
}

///|
/// Bound the work of one query independently from long-running playback.
fn PlaySource::check_window(
  self : PlaySource,
  span : @time.Rational,
  budget : QueryBudget,
) -> Unit raise SourceProblem {
  let width = span.to_double()
  match self.body {
    Pattern(doc) =>
      if budget.excess(doc.query_cost(width)) is Some(detail) {
        let layer = culprit_layer(doc, self.layers, detail.metric, width)
        raise OverLimit(PatternExpansion({ ..detail, layer, }))
      }
    Arrangement(song, repeating) =>
      admit_arrangement(
        song,
        self.info.outline,
        self.layers,
        repeating,
        span,
        budget,
      )
  }
}

///|
priv struct SectionCost {
  events : Double
  work : Double
  width : Double
  heaviest_doc : ScoreDoc?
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
) -> ((Double, String?), (Double, String?)) raise SourceProblem {
  let mut events = (0.0, (None : String?))
  let mut work = (0.0, (None : String?))
  arrangement_windows(
    parts.map(p => p.span),
    duration,
    repeating,
    window_span,
    last_start?,
    counts => {
      let copies : Map[String, Int64] = Map([])
      for i, count in counts {
        if count > 0 {
          let name = parts[i].section
          copies[name] = copies.get(name).unwrap_or(0L) + count.to_int64()
        }
      }
      fn measure(
        previous : (Double, String?),
        weight : (SectionCost) -> Double,
      ) -> (Double, String?) {
        let mut total = 0.0
        let mut largest = 0.0
        let mut section = None
        for name, count in copies {
          let contribution = count.to_double() * weight(costs[name])
          total += contribution
          if contribution > largest {
            largest = contribution
            section = Some(name)
          }
        }
        if total > previous.0 {
          (total, section)
        } else {
          previous
        }
      }
      events = measure(events, item => item.events)
      work = measure(work, item => item.work)
    },
  )
  (events, work)
}

///|
fn magnitude_limit_error(
  measured? : Double,
  section? : String,
  layer? : String,
) -> SourceProblem {
  OverLimit(
    ArrangementExpansion({
      metric: Magnitude,
      measured,
      limit: playback_magnitude_limit,
      section,
      layer,
    }),
  )
}

///|
fn admit_section(
  section : @song.Section[ScoreDoc],
  name : String,
  width : Double,
  layers : LayerIndex,
  budget : QueryBudget,
) -> SectionCost raise SourceProblem {
  let rate = section.rate().factor()
  let growth = rate.num.max(rate.den).to_double()
  let local_width = width * rate.to_double()
  let mut events = 0.0
  let mut work = 0.0
  let mut heaviest = 0.0
  let mut heaviest_doc = None
  for layer in section.layers() {
    let doc = layer.content()
    let cost = doc.query_cost(local_width)
    if budget.excess(cost, section=Some(name)) is Some(detail) {
      let culprit = culprit_layer(doc, layers, detail.metric, local_width)
      raise OverLimit(PatternExpansion({ ..detail, layer: culprit, }))
    }
    let magnitude = cost.magnitude * growth
    guard magnitude <= playback_magnitude_limit else {
      raise magnitude_limit_error(
        measured=magnitude,
        section=name,
        layer?=culprit_layer(doc, layers, Magnitude, local_width),
      )
    }
    events += cost.events
    work += cost.work
    if heaviest_doc is None || cost.work > heaviest {
      heaviest = cost.work
      heaviest_doc = Some(doc)
    }
  }
  { events, work, heaviest_doc, width: local_width, }
}

///|
/// A section can be visited only between its start and the end of the
/// take. Even on repeat the first visit is the longest one possible.
fn QueryBudget::section_width(
  self : QueryBudget,
  span : @pattern.TimeSpan,
  block : @time.Rational,
) -> Double raise SourceProblem {
  match self {
    Live => block.to_double()
    Recording(until~) => {
      if span.begin >= until {
        return 0.0
      }
      let stop = if span.end_ < until { span.end_ } else { until }
      guard stop.checked_sub(span.begin) is Some(length) else {
        raise magnitude_limit_error()
      }
      length.to_double().min(block.to_double())
    }
  }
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
  budget : QueryBudget,
) -> Unit raise SourceProblem {
  let occurrences = song.occurrences()
  let widths : Map[String, Double] = Map([])
  let costs : Map[String, SectionCost] = Map([])
  let duration = song.duration()
  let repeat_den = if repeating { duration.den } else { 1L }
  // Validate placement precision throughout the score, including later parts.
  for part in outline {
    let name = part.section
    ignore(
      placement_grid(
        part.span.begin.den,
        part.span.end_.den,
        repeat_den,
        section=name,
      ),
    )
    let width = budget.section_width(part.span, window_span)
    widths[name] = widths.get(name).unwrap_or(0.0).max(width)
  }
  for i, part in outline {
    let name = part.section
    if !costs.contains(name) {
      costs[name] = admit_section(
        occurrences[i].section(),
        name,
        widths[name],
        layers,
        budget,
      )
    }
  }
  if window_span.num == 0L {
    return
  }
  let last_start = match budget {
    Live => None
    Recording(until~) => {
      guard until.checked_sub(window_span) is Some(start) else {
        raise magnitude_limit_error()
      }
      Some(start)
    }
  }
  let ((events, events_section), (work, work_section)) = exact_arrangement_peak(
    outline,
    costs,
    duration,
    repeating,
    window_span,
    last_start?,
  )
  let worst = budget.events(events, events_section)
  if check_bound(worst, Work, work, budget.work(), work_section)
    is Some((_, detail)) {
    let layer = detail.section.bind(name => {
      let section = costs[name]
      section.heaviest_doc.bind(doc => {
        culprit_layer(doc, layers, detail.metric, section.width)
      })
    })
    raise OverLimit(ArrangementExpansion({ ..detail, layer, }))
  }
}

///|
/// Read the arrangement and mixer settings before measuring a recording.
#internal(offline_rendering)
pub fn read_score(
  text : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PlaySource raise SourceProblem {
  parse_source(text, catalog~)
}

///|
/// Bound a recording by the largest interval it will actually query.
/// A zero-frame recording still validates and lowers the document.
#internal(offline_rendering)
pub fn PlaySource::music(
  self : PlaySource,
  block~ : @time.Rational,
  until~ : @time.Rational,
) -> CompiledMaterial[Unit] raise SourceProblem {
  let window = if until < block { until } else { block }
  self.check_window(window, Recording(until~))
  self.lower(doc => doc.lower())
}
