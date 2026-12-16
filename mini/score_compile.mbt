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
fn song_row(w : FixedArray[Int32], index : Int32) -> Int32 {
  w[15] + 5 + w[w[15] + 4] + 10 * index
}

///|
fn ScoreAudit::measure(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
) -> Bool raise SourceProblem {
  let w = self.costing.words
  let i = self.parts.length()
  let mut grid = ticks
  let (material, rate) = if w[14] == 0 {
    (w[15], one_cycle)
  } else {
    let row = song_row(w, i)
    let section = w[row + 1]
    grid = common_grid(grid, score_i64(w, row + 4))
    grid = common_grid(grid, score_i64(w, row + 8))
    if w[14] == 2 {
      let denominator = score_i64(w, w[15] + 2)
      guard denominator <= SCORE_GROWTH else { raise clock_limit() }
      grid = common_grid(grid, denominator)
    }
    self.compare_words(1 + (w[w[row]] + 3) / 4 + 8)
    (w[section], score_fraction(w, section + 1))
  }
  guard window.span().checked_mul(rate) is Some(width) else {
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
  let mut sum = empty_cost
  let path : ClockPath = { grid, growth: 1L, }
  let growth = path.scaled(rate.num, rate.den)
  for j in 0..<w[material + 1] {
    let entry = w[material + 2 + j]
    if w[14] == 0 {
      self.compare_words(w[w[entry + 4]] + 7)
    }
    sum = sum.plus(
      self.costing.query(
        w[material],
        member_choices(w, entry),
        width,
        false,
        1,
        growth,
      ),
    )
  }
  self.parts.push(sum)
  w[14] == 0 || self.parts.length() == w[w[15] + 4]
}

///|
/// Independent maxima: the busiest window need not be the one with most
/// events. Examine starts immediately after an occurrence enters the window.
fn ScoreAudit::peak(
  self : ScoreAudit,
  width : @time.Rational,
) -> ScoreCost raise SourceProblem {
  let w = self.costing.words
  if w[14] == 0 {
    return self.parts[0]
  }
  let duration = score_fraction(w, w[15])
  let repeat = w[14] == 2
  let points : Array[SweepPoint] = []
  let zero = @time.Rational::from_int(0)
  let precision = OverLimit(
    ArrangementExpansion({
      metric: Magnitude,
      measured: None,
      limit: PLAYBACK_MAGNITUDE_LIMIT,
      section: None,
      layer: None,
    }),
  )
  // For W = kD + r each occurrence contributes k copies, plus the
  // copies intersecting (a-r,b) on the periodic start-time axis. Even
  // at r = 0 an interior cut touches one more copy than a seam cut.
  let (copies, residual) = if repeat {
    guard width.checked_div(duration) is Some(ratio) else { raise precision }
    let k = ratio.floor()
    guard duration.checked_mul(@time.Rational(k, 1L)) is Some(full) &&
      width.checked_sub(full) is Some(rest) else {
      raise precision
    }
    (k.min(CONSTRUCTION_LIMIT.to_int64() + 1L).to_int(), rest)
  } else {
    (0, width)
  }
  let mut base = empty_cost
  for i, c in self.parts {
    if copies > 0 {
      base = base.plus(c.times(copies))
    }
    let pos = song_row(w, i)
    let a = score_fraction(w, pos + 2)
    let b = score_fraction(w, pos + 6)
    for k in 0..<(if repeat { 2 } else { 1 }) {
      let shift = if k == 0 { zero } else { duration }
      guard a.checked_add(shift) is Some(start) &&
        b.checked_add(shift) is Some(stop) else {
        raise precision
      }
      let open = if start <= residual {
        zero
      } else {
        guard start.checked_sub(residual) is Some(t) else { raise precision }
        t
      }
      points.push({ time: open, delta: 1, group: i, })
      points.push({ time: stop, delta: -1, group: i, })
    }
  }
  points.sort_by((x, y) => {
    if x.time == y.time {
      x.delta.compare(y.delta)
    } else {
      x.time.compare(y.time)
    }
  })
  let active = FixedArray::make(self.parts.length(), 0)
  let mut peak = base
  for p in points {
    active[p.group] += p.delta
    if p.delta > 0 {
      let mut cost = base
      for j, item in self.parts {
        if active[j] > 0 {
          cost = cost.plus(item.times(active[j]))
        }
      }
      peak = peak.peak(cost)
    }
  }
  peak
}

///|
fn ScoreAudit::seal(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  keys : FixedArray[FixedArray[@control.Control]],
) -> CompiledScore raise SourceProblem {
  let w = self.costing.words
  let c = self.peak(window.span())
  let mut worst = check_bound(
    None,
    Events,
    c.events.to_double(),
    MAX_EVENTS_PER_QUERY.to_double(),
    None,
  )
  worst = check_bound(
    worst,
    Work,
    c.calls.to_double(),
    PLAYBACK_WORK_LIMIT,
    None,
  )
  worst = check_bound(
    worst,
    Work,
    c.emitted.to_double(),
    SCORE_ROWS.to_double(),
    None,
  )
  worst = check_bound(
    worst,
    Work,
    c.reads.to_double(),
    @build.READ_LIMIT.to_double(),
    None,
  )
  worst = check_bound(
    worst,
    Work,
    c.passes.to_double(),
    PLAYBACK_WORK_LIMIT,
    None,
  )
  if worst is Some((_, d)) {
    if w[14] == 0 {
      raise OverLimit(PatternExpansion(d))
    }
    raise OverLimit(ArrangementExpansion(d))
  }
  if w[14] == 0 {
    let table = w[self.used - 1]
    for i in 0..<w[table] {
      let row = w[table + i + 1]
      let size = w[row + 2]
      let arity = w[row + 3 + size]
      // A concatenation with k leaves has fewer than k internal nodes.
      self.compare_words(
        4 + size + (if w[row + 1] == OVERLAY { 2 * arity } else { arity }),
      )
    }
  }
  let at = self.costing.at
  let size = self.used + 13 + pool_count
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
      c.calls,
      c.passes,
      c.emitted,
      c.events,
      c.reads,
      c.depth,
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
    cost: c,
    comparison: self.comparison,
  }
}

///|
fn ScoreJob::advance(self : ScoreJob) -> CompiledScore? raise SourceProblem {
  let stage = self.stage
  self.stage = Finished
  self.stage = match stage {
    Resolve(input) => Write(input.resolve())
    Write(tracked) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Project(writer, tracked.score, writer.write_body(tracked))
    }
    Project(writer, score, nodes) =>
      Rank(writer, writer.project_score(score, nodes), score.body_at)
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
      let finished = audit.measure(self.window, self.ticks) catch {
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
    Seal(audit) => return Some(audit.seal(self.window, self.ticks, self.keys))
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
) -> ScoreJob {
  guard hz > 0 && hz <= 384000 else { abort("invalid playback format") }
  {
    stage,
    window,
    keys,
    ticks: 240000L * hz.to_int64(),
    buffer: FixedArray::make(SCORE_WORDS, 0),
  }
}
