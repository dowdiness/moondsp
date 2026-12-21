///|
/// The format owner supplies its maximum query window, not the current tempo.
/// A sealed local score owns its exact prefix, never the writer's reusable slot.
priv struct CompiledScore {
  program : @build.Program
  words : FixedArray[Int32]
  ticks : Int64
  window : @pattern.QueryWindow
  cost : ScoreCost
  comparison : Int32
}

///|
priv struct ScoreAudit {
  costing : Costing
  used : Int32
  parts : Array[ScoreCost]
  mut comparison : Int32
}

///|
/// The compiler owns the partial image until the final step. Dropping a job
/// at any yield point cancels it; no cancellation is a source diagnostic.
priv enum ScoreStage {
  Resolve(PlaybackInput)
  Write(TrackedScore)
  WriteDirect(DirectScore)
  Project(ScoreWriter, ResolvedScore, Map[Int32, WrittenNode])
  Rank(ScoreWriter, MusicGraph?, Int32)
  Measure(ScoreAudit)
  Seal(ScoreAudit)
  Finished
}

///|
priv struct ScoreJob {
  mut stage : ScoreStage
  window : @pattern.QueryWindow
  ticks : Int64
  keys : FixedArray[FixedArray[@control.Control]]
  buffer : FixedArray[Int32]
  export_until : @time.Rational?
}

///|
fn ScoreAudit::compare_words(
  self : ScoreAudit,
  count : Int32,
) -> Unit raise SourceProblem {
  guard count <= SCORE_COMPARE_WORDS - self.comparison else {
    raise OverLimit(ConstructionWork(self.costing.at))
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
fn ScoreImage::kind(self : ScoreImage) -> ScoreKindTag {
  match self.0[@build.HEADER_KIND] {
    @build.KIND_LOOP => SinglePattern
    @build.KIND_REPEATING_SONG => RepeatingSong
    _ => OneShotSong
  }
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
fn ScoreImage::occurrence(self : ScoreImage, index : Int32) -> OccurrenceRow {
  let body = self.body_offset()
  OccurrenceRow(body + 5 + self.0[body + 4] + 10 * index)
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
) -> @pattern.TimeSpan {
  @pattern.TimeSpan(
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
fn ScoreAudit::measure(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  export_until? : @time.Rational,
) -> Bool raise SourceProblem {
  let image = ScoreImage(self.costing.words)
  let kind = image.kind()
  let part_index = self.parts.length()
  let mut grid = ticks
  let mut eff_span = window.span()
  if export_until is Some(until) {
    if until.num == 0L {
      self.parts.push(empty_cost)
      return kind is SinglePattern ||
        self.parts.length() == image.occurrence_count()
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
      self.compare_words(row.comparison_words(image))
      if export_until is Some(until) {
        let span = row.cycle_span(image)
        if span.begin >= until {
          self.parts.push(empty_cost)
          return self.parts.length() == image.occurrence_count()
        }
        let stop = if span.end_ < until { span.end_ } else { until }
        guard stop.checked_sub(span.begin) is Some(overlap) else {
          raise magnitude_limit_error()
        }
        if overlap < eff_span {
          eff_span = overlap
        }
      }
      (MaterialTable(image.0[section]), score_fraction(image.0, section + 1))
    }
  }
  guard eff_span.checked_mul(rate) is Some(width) else {
    raise OverLimit(
      ArrangementExpansion({
        metric: Magnitude,
        measured: None,
        limit: playback_magnitude_limit,
        section: None,
        layer: None,
      }),
    )
  }
  let mut part_cost = empty_cost
  let clock_path : ClockPath = { grid, growth: 1L, }
  let growth = clock_path.scaled(rate.num, rate.den)
  let root = material.root_node(image)
  for member_index in 0..<material.member_count(image) {
    let entry = material.member_offset(image, member_index)
    if kind is SinglePattern {
      self.compare_words(image.0[image.0[entry + 4]] + 7)
    }
    part_cost = part_cost.plus(
      self.costing.query(
        root,
        member_choices(image.0, entry),
        width,
        false,
        1,
        growth,
      ),
    )
  }
  self.parts.push(part_cost)
  kind is SinglePattern || self.parts.length() == image.occurrence_count()
}

///|
/// Independent maxima: the busiest window need not be the one with most
/// events. Examine starts immediately after an occurrence enters the window.
fn ScoreAudit::peak(
  self : ScoreAudit,
  width : @time.Rational,
  export_until? : @time.Rational,
) -> ScoreCost raise SourceProblem {
  let image = ScoreImage(self.costing.words)
  guard !(image.kind() is SinglePattern) else { return self.parts[0] }
  let (eff_width, last_start) = match export_until {
    None => (width, None)
    Some(until) => {
      if until.num == 0L {
        return empty_cost
      }
      let w = if until < width { until } else { width }
      guard until.checked_sub(w) is Some(last) else {
        raise magnitude_limit_error()
      }
      (w, Some(last))
    }
  }
  let spans = Array::makei(self.parts.length(), i => {
    image.occurrence(i).cycle_span(image)
  })
  let mut peak = empty_cost
  arrangement_windows(
    spans,
    image.song_duration(),
    image.kind() is RepeatingSong,
    eff_width,
    last_start?,
    counts => {
      let mut window_cost = empty_cost
      for i, count in counts {
        if count > 0 {
          window_cost = window_cost.plus(self.parts[i].times(count))
        }
      }
      peak = peak.peak(window_cost)
    },
  )
  peak
}

///|
fn ScoreAudit::seal(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  keys : FixedArray[FixedArray[@control.Control]],
  export_until? : @time.Rational,
) -> CompiledScore raise SourceProblem {
  let w = self.costing.words
  let image_view = ScoreImage(w)
  let peak_cost = self.peak(window.span(), export_until?)
  let work_limit = match export_until {
    None => PLAYBACK_WORK_LIMIT
    Some(_) => CAPTURE_WORK_LIMIT
  }
  let limits : ReadOnlyArray[(ExpansionMetric, Double, Double)] = [
    (Events, peak_cost.events.to_double(), MAX_EVENTS_PER_QUERY.to_double()),
    (Work, peak_cost.calls.to_double(), work_limit),
    (Work, peak_cost.emitted.to_double(), SCORE_ROWS.to_double()),
    (Work, peak_cost.reads.to_double(), @build.READ_LIMIT.to_double()),
    (Work, peak_cost.passes.to_double(), work_limit),
  ]
  let worst = for entry in limits; worst = None {
    let (metric, measured, limit) = entry
    continue check_bound(worst, metric, measured, limit, None)
  } nobreak {
    worst
  }
  if worst is Some((_, detail)) {
    match image_view.kind() {
      SinglePattern => raise OverLimit(PatternExpansion(detail))
      OneShotSong | RepeatingSong =>
        raise OverLimit(ArrangementExpansion(detail))
    }
  }
  if image_view.kind() is SinglePattern {
    let rank_table = w[self.used - 1]
    for i in 0..<w[rank_table] {
      let row = w[rank_table + i + 1]
      let size = w[row + 2]
      let arity = w[row + 3 + size]
      // A concatenation with k leaves has fewer than k internal nodes.
      self.compare_words(
        4 + size + (if w[row + 1] == OVERLAY { 2 * arity } else { arity }),
      )
    }
  }
  let at = self.costing.at
  let size = self.used + 13 + keys.length()
  guard size <= @build.SLOT_WORDS else { raise OverLimit(ScoreCapacity(at)) }
  let maxima = self.costing.follower_maxima(keys)
  let image = FixedArray::make(size, 0)
  for i in 0..<self.used {
    image[i] = w[i]
  }
  let writer : ScoreWriter = { words: image, used: self.used, }
  writer.pair(ticks, at)
  writer.rational(window.span(), at)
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
  }
}

///|
fn ScoreJob::advance(self : ScoreJob) -> CompiledScore? raise SourceProblem {
  let stage = self.stage
  let live = self.export_until is None
  self.stage = Finished
  self.stage = match stage {
    Resolve(input) => Write(input.resolve())
    Write(tracked) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Project(writer, tracked.score, writer.write_body(tracked, live~))
    }
    WriteDirect(direct) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Rank(writer, writer.write_direct(direct, live~), 0)
    }
    Project(writer, score, nodes) =>
      Rank(writer, writer.project_score(score, nodes, live~), score.body_at)
    Rank(writer, music, at) => {
      if music is Some(graph) {
        graph.write_index(writer, at)
      }
      let costing : Costing = {
        words: self.buffer,
        at,
        remaining: CONSTRUCTION_LIMIT,
      }
      let audit : ScoreAudit = {
        costing,
        used: writer.used,
        parts: [],
        comparison: 0,
      }
      if self.buffer[14] != 0 && self.buffer[self.buffer[15] + 4] == 0 {
        Seal(audit)
      } else {
        Measure(audit)
      }
    }
    Measure(audit) => {
      let finished = audit.measure(
        self.window,
        self.ticks,
        export_until?=self.export_until,
      ) catch {
        OverLimit(PatternExpansion(detail)) if self.buffer[14] != 0 =>
          raise OverLimit(ArrangementExpansion(detail))
        error => raise error
      }
      if finished {
        Seal(audit)
      } else {
        Measure(audit)
      }
    }
    Seal(audit) =>
      return Some(
        audit.seal(
          self.window,
          self.ticks,
          self.keys,
          export_until?=self.export_until,
        ),
      )
    Finished => abort("score job already consumed")
  }
  None
}

///|
fn compile_score(
  input : PlaybackInput,
  window : @pattern.QueryWindow,
  hz : Int32,
  keys : FixedArray[FixedArray[@control.Control]],
) -> ScoreJob {
  score_job(Resolve(input), window, hz, keys)
}

///|
fn score_job(
  stage : ScoreStage,
  window : @pattern.QueryWindow,
  hz : Int32,
  keys : FixedArray[FixedArray[@control.Control]],
  export_until? : @time.Rational,
) -> ScoreJob {
  guard hz > 0 && hz <= 384000 else { abort("invalid playback format") }
  {
    stage,
    window,
    keys,
    ticks: 240000L * hz.to_int64(),
    buffer: FixedArray::make(SCORE_WORDS, 0),
    export_until,
  }
}
