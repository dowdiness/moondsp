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
const PLAYBACK_DEPTH_LIMIT : Int32 = 64

///|
/// How far exact times may grow before their 64-bit parts could overflow.
/// Kept safely below `Int64::max_value / FASTEST_SCALE` (~1.0e8, where
/// `FASTEST_SCALE = 92,160,000,000` at 384 kHz) so `Rational` operations on
/// clock-scaled block boundaries (`9.216e10 * 1.0e7 = 9.216e17 < 9.223e18`)
/// cannot overflow `Int64` into negative denominators.
const PLAYBACK_MAGNITUDE_LIMIT : Double = 1.0e7

///|
const INT64_MAX : Int64 = 9223372036854775807L

///|
fn gcd_i64(a : Int64, b : Int64) -> Int64 {
  for x = a, y = b; y != 0L; {
    continue y, x % y
  } nobreak {
    x
  }
}

///|
fn checked_mul_i64(a : Int64, b : Int64) -> Int64? {
  guard a >= 0L && b >= 0L else { return None }
  if a != 0L && b > INT64_MAX / a {
    None
  } else {
    Some(a * b)
  }
}

///|
fn checked_lcm_i64(a : Int64, b : Int64) -> Int64? {
  guard a > 0L && b > 0L else { return None }
  checked_mul_i64(a / gcd_i64(a, b), b)
}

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
  work_limit~ : Double = PLAYBACK_WORK_LIMIT,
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
    PLAYBACK_MAGNITUDE_LIMIT,
    section,
  )
  worst.map(pair => pair.1)
}

///|
/// Whether one query of what `cost` bounds can run within a block: its work,
/// call depth and exact-time growth fit. How many events it may return is
/// up to whoever reads them.
fn query_affordable(cost : @pattern.QueryCost) -> Bool {
  query_excess(cost) is None
}

///|
/// Whether `doc` can be lowered without exponential expansion or excessive
/// recursion depth.
fn doc_lowerable(doc : ScoreDoc) -> Bool {
  query_affordable(doc.query_cost(0.0))
}

///|
/// Check whether `doc` can be lowered without exponential expansion or
/// excessive recursion depth. Evaluated at zero query width so dense-in-time
/// patterns remain parseable while DAGs that expand entries exponentially
/// (such as `let b = a + a; ...`) or nest too deeply are rejected before
/// lowering.
fn check_doc_lowerable(
  doc : ScoreDoc,
  layers : LayerIndex,
  section~ : String? = None,
) -> Unit raise SourceProblem {
  if query_excess(doc.query_cost(0.0), section~) is Some(detail) {
    let layer = culprit_layer(doc, layers, detail.metric, 0.0)
    raise OverLimit(PatternExpansion({ ..detail, layer, }))
  }
}

///|
/// Return the worst exceeded bound for `queries` queries of `cost` in one
/// audio block, or `None` when every bound fits.
fn block_excess(
  cost : @pattern.QueryCost,
  queries~ : Double = 1.0,
  section~ : String? = None,
) -> ExpansionDetail? {
  let mut worst : (Double, ExpansionDetail)? = None
  worst = check_bound(
    worst,
    Events,
    cost.events * queries,
    MAX_EVENTS_PER_QUERY.to_double(),
    section,
  )
  worst = check_bound(
    worst,
    Work,
    cost.work * queries,
    PLAYBACK_WORK_LIMIT,
    section,
  )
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
    cost.magnitude,
    PLAYBACK_MAGNITUDE_LIMIT,
    section,
  )
  worst.map(pair => pair.1)
}

///|
/// The most occurrences, fills included, a playable song may have.
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 128

///|
/// A source the player it was admitted for can afford. Only
/// `PlaySource::admit` makes one.
priv struct AdmittedSource {
  source : PlaySource
  playable : Playable
}

///|
/// This source, admitted for blocks `window` long, or why one query of such a
/// block could cost more than playback affords. Each document is costed as
/// `pattern` lowers it, before it is lowered.
fn PlaySource::admit(
  self : PlaySource,
  window : @pattern.QueryWindow,
) -> AdmittedSource raise SourceProblem {
  let width = window.span().to_double()
  match self.body {
    Pattern(doc) =>
      if block_excess(doc.query_cost(width)) is Some(detail) {
        let layer = culprit_layer(doc, self.layers, detail.metric, width)
        raise OverLimit(PatternExpansion({ ..detail, layer, }))
      }
    Arrangement(song, repeating) =>
      admit_arrangement(
        song,
        self.outline,
        self.layers,
        repeating,
        window.span(),
      )
  }
  let material : AdmittedMaterial = match self.lower() {
    Pattern(snapshot) => {
      guard snapshot.looping() is Some(looping) else {
        raise OverLimit(EntryPeriod)
      }
      Loop(looping)
    }
    Song(song, repeat) => Song(song, repeat)
  }
  {
    source: self,
    playable: {
      catalog: self.catalog,
      material,
      bpm: self.bpm(),
      delay: self.delay(),
      master: self.master(),
      window,
      outline: self.outline,
      solo_sources: self.solo_sources,
      warnings: self.warnings,
    },
  }
}

///|
priv struct OccurrenceCost {
  section_name : String?
  start : @time.Rational
  end_ : @time.Rational
  events : Double
  work : Double
  depth : Int32
  magnitude : Double
  /// The section layer with the highest magnitude (for refusal diagnostics).
  heaviest_doc : ScoreDoc?
}

///|
priv struct CostGroup {
  section_name : String?
  events : Double
  work : Double
}

///|
priv struct SweepPoint {
  time : @time.Rational
  /// -1 when an occurrence leaves the active window (ordered first at equal
  /// times because active windows are open on the right), +1 when it enters.
  delta : Int32
  group : Int32
}

///|
/// Return the section name contributing the largest share of `weight` among
/// the currently active groups.
fn peak_section_groups(
  groups : Array[CostGroup],
  active : Array[Int32],
  weight : (CostGroup) -> Double,
) -> String? {
  let totals : Map[String, Double] = Map([])
  let mut best_name : String? = None
  let mut best_weight = -1.0
  for i, group in groups {
    let count = active[i]
    if count <= 0 {
      continue
    }
    let contrib = weight(group) * count.to_double()
    match group.section_name {
      Some(name) => {
        let total = totals.get(name).unwrap_or(0.0) + contrib
        totals[name] = total
        if !(total <= best_weight) {
          best_weight = total
          best_name = Some(name)
        }
      }
      None =>
        if !(contrib <= best_weight) {
          best_weight = contrib
          best_name = None
        }
    }
  }
  best_name
}

///|
/// Return the section name contributing the largest share of `weight` among
/// all occurrence entries.
fn peak_section(
  entries : Array[OccurrenceCost],
  active : Array[Int32],
  weight : (OccurrenceCost) -> Double,
) -> String? {
  let totals : Map[String, Double] = Map([])
  let mut best_name : String? = None
  let mut best_weight = -1.0
  for i, entry in entries {
    let count = active[i]
    if count <= 0 {
      continue
    }
    let contrib = weight(entry) * count.to_double()
    match entry.section_name {
      Some(name) => {
        let total = totals.get(name).unwrap_or(0.0) + contrib
        totals[name] = total
        if !(total <= best_weight) {
          best_weight = total
          best_name = Some(name)
        }
      }
      None =>
        if !(contrib <= best_weight) {
          best_weight = contrib
          best_name = None
        }
    }
  }
  best_name
}

///|
/// Exact worst-case simultaneous `(events, work)` over all block windows
/// `[t, t + window_span)` (`t >= 0`), returning `None` if checked rational
/// arithmetic overflows on `window_span`.
fn exact_arrangement_peak(
  entries : Array[OccurrenceCost],
  duration : @time.Rational,
  repeating : Bool,
  window_span : @time.Rational,
) -> ((Double, String?), (Double, String?))? {
  // Pre-group identical (section_name, events, work) entries once so repeated
  // occurrences multiply rather than accumulating floating-point drift, and
  // the sweep stays linear per timestamp batch without inner-loop allocations.
  let groups : Array[CostGroup] = []
  let group_of = Array::make(entries.length(), 0)
  for idx, entry in entries {
    let mut found = -1
    for g, group in groups {
      if group.section_name == entry.section_name &&
        group.events == entry.events &&
        group.work == entry.work {
        found = g
        break
      }
    }
    if found >= 0 {
      group_of[idx] = found
    } else {
      group_of[idx] = groups.length()
      groups.push({
        section_name: entry.section_name,
        events: entry.events,
        work: entry.work,
      })
    }
  }
  let zero = @time.Rational::from_int(0)
  let sweep : Array[SweepPoint] = []
  for idx, entry in entries {
    let group = group_of[idx]
    let open_start = if entry.start > window_span {
      match entry.start.checked_sub(window_span) {
        Some(t) => t
        None => return None
      }
    } else {
      zero
    }
    sweep.push({ time: open_start, delta: 1, group, })
    sweep.push({ time: entry.end_, delta: -1, group, })
    if repeating {
      guard entry.start.checked_add(duration) is Some(shifted_start) &&
        entry.end_.checked_add(duration) is Some(shifted_end) &&
        shifted_start >= window_span &&
        shifted_start.checked_sub(window_span) is Some(shifted_open_start) else {
        return None
      }
      sweep.push({ time: shifted_open_start, delta: 1, group, })
      sweep.push({ time: shifted_end, delta: -1, group, })
    }
  }
  sweep.sort_by((a, b) => {
    let cmp = a.time.compare(b.time)
    if cmp != 0 {
      cmp
    } else {
      a.delta.compare(b.delta)
    }
  })
  let active = Array::make(groups.length(), 0)
  let mut peak_events = 0.0
  let mut peak_events_section : String? = None
  let mut peak_work = 0.0
  let mut peak_work_section : String? = None
  let n = sweep.length()
  let mut pos = 0
  while pos < n {
    let t = sweep[pos].time
    let mut saw_enter = false
    while pos < n && sweep[pos].time == t {
      let point = sweep[pos]
      active[point.group] += point.delta
      if point.delta > 0 {
        saw_enter = true
      }
      pos += 1
    }
    if saw_enter {
      let mut cur_events = 0.0
      let mut cur_work = 0.0
      for g, group in groups {
        let count = active[g]
        if count > 0 {
          let c = count.to_double()
          cur_events += group.events * c
          cur_work += group.work * c
        }
      }
      if !(cur_events <= peak_events) {
        peak_events = cur_events
        peak_events_section = peak_section_groups(groups, active, g => g.events)
      }
      if !(cur_work <= peak_work) {
        peak_work = cur_work
        peak_work_section = peak_section_groups(groups, active, g => g.work)
      }
    }
  }
  Some(((peak_events, peak_events_section), (peak_work, peak_work_section)))
}

///|
/// A block query of a song queries each occurrence it overlaps, so the peak
/// simultaneous events and work across all occurrences any block `[t, t + span)`
/// can intersect must fit within one block, and fractional arrangement
/// positions (starts, ends, duration, and denominator LCM) must keep
/// exact-time arithmetic within `PLAYBACK_MAGNITUDE_LIMIT`.
fn admit_arrangement(
  song : @song.Song[ScoreDoc],
  outline : Array[PartOutline],
  layers : LayerIndex,
  repeating : Bool,
  window_span : @time.Rational,
) -> Unit raise SourceProblem {
  let width = window_span.to_double()
  let occurrences = song.occurrences()
  guard occurrences.length() <= PLAYBACK_OCCURRENCE_LIMIT else {
    raise OverLimit(Occurrences)
  }
  let section_names : Map[String, String] = Map([])
  for part in outline {
    section_names[part.id.value()] = part.section
  }
  let duration = song.duration()
  guard duration.num > 0L && duration.den > 0L else {
    raise OverLimit(
      ArrangementExpansion({
        metric: Magnitude,
        measured: None,
        limit: PLAYBACK_MAGNITUDE_LIMIT,
        section: None,
        layer: None,
      }),
    )
  }
  let duration_scale = if duration.den == 1L {
    duration.den.to_double()
  } else {
    duration.den.to_double().max(duration.num.to_double())
  }
  guard duration_scale <= PLAYBACK_MAGNITUDE_LIMIT else {
    raise OverLimit(
      ArrangementExpansion({
        metric: Magnitude,
        measured: Some(duration_scale),
        limit: PLAYBACK_MAGNITUDE_LIMIT,
        section: None,
        layer: None,
      }),
    )
  }
  let mut lcm_den = duration.den
  let occ_costs : Array[OccurrenceCost] = []
  let mut minimum_length = duration.to_double()
  let mut maximum_overlap = 0
  for occurrence in occurrences {
    let section_name = match section_names.get(occurrence.id().value()) {
      Some(name) => Some(name)
      None => Some(occurrence.section().id().value())
    }
    let start = occurrence.start()
    let end_ = occurrence.end_()
    let length = occurrence.section().length_cycles()
    let rate = occurrence.section().rate().factor()
    guard start.num >= 0L &&
      start.den > 0L &&
      end_.num > 0L &&
      end_.den > 0L &&
      length.num > 0L &&
      length.den > 0L &&
      rate.num > 0L &&
      rate.den > 0L else {
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: None,
          limit: PLAYBACK_MAGNITUDE_LIMIT,
          section: section_name,
          layer: None,
        }),
      )
    }
    guard checked_lcm_i64(lcm_den, start.den) is Some(next_lcm) &&
      checked_lcm_i64(next_lcm, end_.den) is Some(next_lcm) &&
      checked_lcm_i64(next_lcm, length.den) is Some(next_lcm) else {
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: None,
          limit: PLAYBACK_MAGNITUDE_LIMIT,
          section: section_name,
          layer: None,
        }),
      )
    }
    guard next_lcm.to_double() <= PLAYBACK_MAGNITUDE_LIMIT else {
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: Some(next_lcm.to_double()),
          limit: PLAYBACK_MAGNITUDE_LIMIT,
          section: section_name,
          layer: None,
        }),
      )
    }
    lcm_den = next_lcm
    let start_den = start.den.to_double()
    let end_den = end_.den.to_double()
    let rate_growth = rate.num.max(rate.den).to_double()
    let mut position_growth = start_den.max(end_den)
    if start.den > 1L {
      position_growth = position_growth
        .max(start.num.to_double())
        .max((end_.to_double() + width + 1.0) * start_den)
    }
    if end_.den > 1L {
      position_growth = position_growth.max(end_.num.to_double())
    }
    let timing_growth = position_growth * rate_growth
    guard timing_growth <= PLAYBACK_MAGNITUDE_LIMIT else {
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: Some(timing_growth),
          limit: PLAYBACK_MAGNITUDE_LIMIT,
          section: section_name,
          layer: None,
        }),
      )
    }
    let mut occ_events = 0.0
    let mut occ_work = 0.0
    let mut occ_depth = 0
    let mut occ_magnitude = 1.0
    let mut heaviest_doc : ScoreDoc? = None
    for layer in occurrence.section().layers() {
      let content = layer.content()
      let cost = content.query_cost(width)
      if block_excess(cost, section=section_name) is Some(detail) {
        let culprit = culprit_layer(content, layers, detail.metric, width)
        raise OverLimit(PatternExpansion({ ..detail, layer: culprit, }))
      }
      let layer_magnitude = cost.magnitude * rate_growth * position_growth
      guard layer_magnitude <= PLAYBACK_MAGNITUDE_LIMIT else {
        let culprit = culprit_layer(content, layers, Magnitude, width)
        raise OverLimit(
          ArrangementExpansion({
            metric: Magnitude,
            measured: Some(layer_magnitude),
            limit: PLAYBACK_MAGNITUDE_LIMIT,
            section: section_name,
            layer: culprit,
          }),
        )
      }
      occ_events += cost.events
      occ_work += cost.work
      occ_depth = occ_depth.max(cost.depth)
      if heaviest_doc is None || !(cost.magnitude <= occ_magnitude) {
        occ_magnitude = occ_magnitude.max(cost.magnitude)
        heaviest_doc = Some(content)
      }
    }
    occ_costs.push({
      section_name,
      start,
      end_,
      events: occ_events,
      work: occ_work,
      depth: occ_depth,
      magnitude: occ_magnitude,
      heaviest_doc,
    })
    minimum_length = minimum_length.min(length.to_double())
    let mut overlap = 0
    for other in occurrences {
      if other.start() <= occurrence.start() &&
        occurrence.start() < other.end_() {
        overlap += 1
      }
    }
    maximum_overlap = maximum_overlap.max(overlap)
  }
  let arrangement_growth = if lcm_den > 1L {
    lcm_den
    .to_double()
    .max((duration.to_double() + width + 1.0) * lcm_den.to_double())
  } else {
    1.0
  }
  guard arrangement_growth <= PLAYBACK_MAGNITUDE_LIMIT else {
    raise OverLimit(
      ArrangementExpansion({
        metric: Magnitude,
        measured: Some(arrangement_growth),
        limit: PLAYBACK_MAGNITUDE_LIMIT,
        section: None,
        layer: None,
      }),
    )
  }
  let mut worst : (Double, ExpansionDetail)? = None
  if repeating && window_span >= duration {
    // A block at least as wide as one repetition can touch at most
    // ceil(width / duration) + 1 repetitions of the song.
    let reps = (width / duration.to_double()).ceil() + 1.0
    let all_active = Array::make(occ_costs.length(), 1)
    let mut total_events = 0.0
    let mut total_work = 0.0
    for entry in occ_costs {
      total_events += entry.events * reps
      total_work += entry.work * reps
    }
    let events_section = peak_section(occ_costs, all_active, e => e.events)
    let work_section = peak_section(occ_costs, all_active, e => e.work)
    worst = check_bound(
      worst,
      Events,
      total_events,
      MAX_EVENTS_PER_QUERY.to_double(),
      events_section,
    )
    worst = check_bound(
      worst,
      Work,
      total_work,
      PLAYBACK_WORK_LIMIT,
      work_section,
    )
  } else {
    match exact_arrangement_peak(occ_costs, duration, repeating, window_span) {
      Some(((peak_events, events_section), (peak_work, work_section))) => {
        worst = check_bound(
          worst,
          Events,
          peak_events,
          MAX_EVENTS_PER_QUERY.to_double(),
          events_section,
        )
        worst = check_bound(
          worst,
          Work,
          peak_work,
          PLAYBACK_WORK_LIMIT,
          work_section,
        )
      }
      None => {
        // Fallback if checked Rational subtraction overflows on window_span.
        let parts = (maximum_overlap.to_double() *
        ((width / minimum_length).ceil() + 2.0)).min(
          occurrences.length().to_double(),
        )
        let queries = parts * (if repeating { 2.0 } else { 1.0 })
        for entry in occ_costs {
          worst = check_bound(
            worst,
            Events,
            entry.events * queries,
            MAX_EVENTS_PER_QUERY.to_double(),
            entry.section_name,
          )
          worst = check_bound(
            worst,
            Work,
            entry.work * queries,
            PLAYBACK_WORK_LIMIT,
            entry.section_name,
          )
          worst = check_bound(
            worst,
            Depth,
            entry.depth.to_double(),
            PLAYBACK_DEPTH_LIMIT.to_double(),
            entry.section_name,
          )
          worst = check_bound(
            worst,
            Magnitude,
            entry.magnitude,
            PLAYBACK_MAGNITUDE_LIMIT,
            entry.section_name,
          )
        }
      }
    }
  }
  for entry in occ_costs {
    let measured = entry.magnitude * arrangement_growth
    if !(measured <= PLAYBACK_MAGNITUDE_LIMIT) {
      let culprit = match entry.heaviest_doc {
        Some(doc) => culprit_layer(doc, layers, Magnitude, width)
        None => None
      }
      worst = check_bound(
        worst,
        Magnitude,
        measured,
        PLAYBACK_MAGNITUDE_LIMIT,
        entry.section_name,
        layer=culprit,
      )
    }
  }
  if worst is Some((_, detail)) {
    let resolved_layer = match (detail.layer, detail.section) {
      (Some(_), _) => detail.layer
      (None, Some(sec)) => {
        let mut found : String? = None
        for entry in occ_costs {
          if entry.section_name == Some(sec) && entry.heaviest_doc is Some(doc) {
            found = culprit_layer(doc, layers, detail.metric, width)
            break
          }
        }
        found
      }
      (None, None) => None
    }
    raise OverLimit(ArrangementExpansion({ ..detail, layer: resolved_layer, }))
  }
}
