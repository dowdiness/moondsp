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
/// Whether a score is being compiled for real-time playback or finite offline export.
priv enum CompileTarget {
  LivePlayback
  OfflineExport(until~ : @time.Rational)
}

///|
priv struct ScoreAudit {
  costing : Costing
  used : Int32
  parts : Array[ScoreCost]
  mut comparison : Int32
  info : ScoreInfo?
}

///|
/// The compiler owns the partial image until the final step. Dropping a job
/// at any yield point cancels it; no cancellation is a source diagnostic.
priv enum ScoreStage {
  Resolve(PlaybackInput)
  Write(PendingScore)
  Project(ScoreWriter, ResolvedScore, Map[Int32, WrittenNode])
  Rank(ScoreWriter, MusicGraph?, Int32, ScoreInfo?)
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
  pool_voices : FixedArray[Int32]
  buffer : FixedArray[Int32]
  target : CompileTarget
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
/// Unboxed offset of a single-pattern score's rank table.
priv struct RankTable(Int32)

///|
/// Unboxed offset of one member row inside a rank table.
priv struct MemberRow(Int32)

///|
fn ScoreImage::kind(self : ScoreImage) -> ScoreKindTag {
  match self.0[@build.HEADER_KIND] {
    @build.KIND_LOOP => SinglePattern
    @build.KIND_REPEATING_SONG => RepeatingSong
    _ => OneShotSong
  }
}

///|
fn ScoreImage::is_arrangement(self : ScoreImage) -> Bool {
  !(self.kind() is SinglePattern)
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
fn ScoreImage::has_empty_arrangement(self : ScoreImage) -> Bool {
  self.is_arrangement() && self.occurrence_count() == 0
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
fn ScoreImage::rank_table(self : ScoreImage, used : Int32) -> RankTable {
  RankTable(self.0[used - 1])
}

///|
fn RankTable::entry_count(self : RankTable, image : ScoreImage) -> Int32 {
  image.0[self.0]
}

///|
fn RankTable::row(
  self : RankTable,
  image : ScoreImage,
  index : Int32,
) -> MemberRow {
  MemberRow(image.0[self.0 + index + 1])
}

///|
fn MemberRow::comparison_words(self : MemberRow, image : ScoreImage) -> Int32 {
  let w = image.0
  let size = w[self.0 + 2]
  let arity = w[self.0 + 3 + size]
  // A concatenation with k leaves has fewer than k internal nodes.
  4 + size + (if w[self.0 + 1] == OVERLAY { 2 * arity } else { arity })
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
/// Resolve the outermost named `let` binding (or unnamed top-level stack
/// branch `#N`) for a compiled member on the cold failure path.
fn ScoreImage::member_layer_name(
  self : ScoreImage,
  root : Int32,
  choice : Int32,
  definitions : Map[Int64, String],
) -> String? {
  let w = self.0
  let mut p = root
  let mut c = choice
  let mut stack_branch : Int32? = None
  for _ in 0..<PLAYBACK_DEPTH_LIMIT {
    let tag = w[p]
    match tag {
      @build.TAG_REFERENCE => {
        let def_serial = score_i64(w, p + 9)
        if definitions.get(def_serial) is Some(name) {
          return Some(name)
        }
        p = w[p + 4]
      }
      @build.TAG_STACK =>
        if c != 0 {
          let branch = w[c]
          if stack_branch is None {
            stack_branch = Some(branch + 1)
          }
          p = w[p + 4 + branch]
          c = c + 1
        } else {
          break
        }
      @build.TAG_FRAME
      | @build.TAG_DEGRADE
      | @build.TAG_FAST
      | @build.TAG_SLOW
      | @build.TAG_REV
      | @build.TAG_ITER
      | @build.TAG_PLY
      | @build.TAG_EUCLID
      | @build.TAG_EVERY
      | @build.TAG_JUX
      | @build.TAG_INSTRUMENTS
      | @build.TAG_SLICE
      | @build.TAG_SCALAR
      | @build.TAG_CONTROL => p = w[p + 4]
      _ => break
    }
  }
  stack_branch.map(index => "#\{index}")
}

///|
fn ScoreAudit::part_query_setup(
  self : ScoreAudit,
  part_index : Int32,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> (MaterialTable, @time.Rational, ClockPath)? raise SourceProblem {
  let image = ScoreImage(self.costing.words)
  let kind = image.kind()
  let mut grid = ticks
  let mut eff_span = window.span()
  if target is OfflineExport(until~) {
    if until.num == 0L {
      return None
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
      if target is OfflineExport(until~) {
        let span = row.cycle_span(image)
        if span.begin >= until {
          return None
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
    raise magnitude_limit_error()
  }
  let clock_path : ClockPath = { grid, growth: 1L, }
  let growth = clock_path.scaled(rate.num, rate.den)
  Some((material, width, growth))
}

///|
fn ScoreAudit::measure(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
) -> Bool raise SourceProblem {
  let image = ScoreImage(self.costing.words)
  let kind = image.kind()
  let part_index = self.parts.length()
  if !(kind is SinglePattern) &&
    !(target is OfflineExport(until={ num: 0L, .. })) {
    self.compare_words(image.occurrence(part_index).comparison_words(image))
  }
  guard self.part_query_setup(part_index, window, ticks, target)
    is Some((material, width, growth)) else {
    self.parts.push(empty_cost)
    return kind is SinglePattern ||
      self.parts.length() == image.occurrence_count()
  }
  let mut part_cost = empty_cost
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
priv struct PeakSnapshot {
  value : Int32
  at : @time.Rational
  active : FixedArray[Int32]
}

///|
fn empty_snapshot() -> PeakSnapshot {
  { value: 0, at: @time.Rational::from_int(0), active: [], }
}

///|
fn PeakSnapshot::update(
  self : PeakSnapshot,
  value : Int32,
  at : @time.Rational,
  counts : ArrayView[Int32],
) -> PeakSnapshot {
  if value > self.value {
    { value, at, active: FixedArray::makei(counts.length(), i => counts[i]), }
  } else {
    self
  }
}

///|
priv struct PeakAudit {
  cost : ScoreCost
  events : PeakSnapshot
  calls : PeakSnapshot
  emitted : PeakSnapshot
  reads : PeakSnapshot
  passes : PeakSnapshot
  eff_width : @time.Rational
}

///|
/// Independent maxima: the busiest window need not be the one with most
/// events. Examine starts immediately after an occurrence enters the window.
fn ScoreAudit::peak(
  self : ScoreAudit,
  width : @time.Rational,
  target : CompileTarget,
) -> PeakAudit raise SourceProblem {
  let image = ScoreImage(self.costing.words)
  if image.kind() is SinglePattern {
    let cost = self.parts[0]
    let single_active : FixedArray[Int32] = [1]
    let zero = @time.Rational::from_int(0)
    return {
      cost,
      events: { value: cost.events, at: zero, active: single_active, },
      calls: { value: cost.calls, at: zero, active: single_active, },
      emitted: { value: cost.emitted, at: zero, active: single_active, },
      reads: { value: cost.reads, at: zero, active: single_active, },
      passes: { value: cost.passes, at: zero, active: single_active, },
      eff_width: width,
    }
  }
  let (eff_width, last_start) = match target {
    LivePlayback => (width, None)
    OfflineExport(until~) => {
      if until.num == 0L {
        let empty = empty_snapshot()
        return {
          cost: empty_cost,
          events: empty,
          calls: empty,
          emitted: empty,
          reads: empty,
          passes: empty,
          eff_width: until,
        }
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
  let mut cost = empty_cost
  let mut events = empty_snapshot()
  let mut calls = empty_snapshot()
  let mut emitted = empty_snapshot()
  let mut reads = empty_snapshot()
  let mut passes = empty_snapshot()
  arrangement_windows(
    spans,
    image.song_duration(),
    image.kind() is RepeatingSong,
    eff_width,
    last_start?,
    (at, counts) => {
      let mut window_cost = empty_cost
      for i, count in counts {
        if count > 0 {
          window_cost = window_cost.plus(self.parts[i].times(count))
        }
      }
      cost = cost.peak(window_cost)
      events = events.update(window_cost.events, at, counts)
      calls = calls.update(window_cost.calls, at, counts)
      emitted = emitted.update(window_cost.emitted, at, counts)
      reads = reads.update(window_cost.reads, at, counts)
      passes = passes.update(window_cost.passes, at, counts)
    },
  )
  { cost, events, calls, emitted, reads, passes, eff_width, }
}

///|
fn pool_label(pool : Int32) -> String {
  if pool == 0 {
    "sampler"
  } else if pool < instrument_base {
    score_drums[pool - 1].name()
  } else {
    let instruments = @sound.Instrument::all()
    let index = pool - instrument_base
    if index < instruments.length() {
      instruments[index].name()
    } else {
      "pool #\{pool}"
    }
  }
}

///|
fn cost_for_budget(cost : ScoreCost, budget : PlaybackBudget) -> Int32 {
  match budget {
    EventsPerBlock => cost.events
    QueryCalls => cost.calls
    EmittedRows => cost.emitted
    BlockReadBudget => cost.reads
    QueryPasses => cost.passes
    QueryDepth => cost.depth
    TimePrecision => 0
  }
}

///|
fn ScoreAudit::definition_names(self : ScoreAudit) -> Map[Int64, String] {
  let names : Map[Int64, String] = Map([])
  if self.info is Some(info) && info.sources is Mini(sources) {
    for def in sources.definitions {
      names[def.id.serial()] = def.name
    }
  }
  names
}

///|
fn ScoreAudit::section_name(self : ScoreAudit, part_index : Int32) -> String? {
  match self.info {
    Some(info) if part_index < info.outline.length() =>
      Some(info.outline[part_index].section)
    _ => None
  }
}

///|
/// Cold-path attribution: re-measure individual members in the winning peak
/// window to rank the top contributors for the exceeded budget.
fn ScoreAudit::attribute_budget(
  self : ScoreAudit,
  budget : PlaybackBudget,
  snapshot : PeakSnapshot,
  window : @pattern.QueryWindow,
  ticks : Int64,
  target : CompileTarget,
  pool_voices : FixedArray[Int32],
  maxima : FixedArray[Int32],
) -> ReadOnlyArray[BudgetShare] {
  let image = ScoreImage(self.costing.words)
  let definitions = self.definition_names()
  let shares : Array[BudgetShare] = []
  let scratch : Costing = {
    words: self.costing.words,
    at: self.costing.at,
    remaining: CONSTRUCTION_LIMIT,
  }
  for part_index, count in snapshot.active {
    if count <= 0 {
      continue
    }
    let section = self.section_name(part_index)
    let setup = self.part_query_setup(part_index, window, ticks, target) catch {
      _ => None
    }
    guard setup is Some((material, width, growth)) else { continue }
    let root = material.root_node(image)
    for member_index in 0..<material.member_count(image) {
      let entry = material.member_offset(image, member_index)
      let choice = member_choices(image.0, entry)
      let member_cost = scratch.query(root, choice, width, false, 1, growth) catch {
        _ => empty_cost
      }
      let used = count.to_double() *
        cost_for_budget(member_cost, budget).to_double()
      if used > 0.0 {
        let layer = image.member_layer_name(root, choice, definitions)
        shares.push(BudgetShare(used~, section?, layer?))
      }
    }
  }
  if budget is BlockReadBudget {
    for pool_index, maximum in maxima {
      if maximum > 0 {
        let voices = if pool_index < pool_voices.length() {
          pool_voices[pool_index].to_int64()
        } else {
          1L
        }
        let follower_reads = (voices * maximum.to_int64()).to_double()
        if follower_reads > 0.0 {
          shares.push(
            BudgetShare(
              used=follower_reads,
              layer="\{pool_label(pool_index)} followers",
            ),
          )
        }
      }
    }
  }
  top_heaviest(shares)
}

///|
fn ScoreAudit::seal(
  self : ScoreAudit,
  window : @pattern.QueryWindow,
  ticks : Int64,
  keys : FixedArray[FixedArray[@control.Control]],
  pool_voices : FixedArray[Int32],
  target : CompileTarget,
) -> CompiledScore raise SourceProblem {
  let w = self.costing.words
  let image_view = ScoreImage(w)
  let peak = self.peak(window.span(), target)
  let peak_cost = peak.cost
  let maxima = self.costing.follower_maxima(keys)
  let total_reads = for i, maximum in maxima; sum = peak_cost.reads.to_int64() {
    let voices = if i < pool_voices.length() {
      pool_voices[i].to_int64()
    } else {
      1L
    }
    continue sum + voices * maximum.to_int64()
  } nobreak {
    sum
  }
  let work_limit = match target {
    LivePlayback => PLAYBACK_WORK_LIMIT
    OfflineExport(_) => CAPTURE_WORK_LIMIT
  }
  let limits : ReadOnlyArray[(PlaybackBudget, Double, Double)] = [
    (
      EventsPerBlock,
      peak_cost.events.to_double(),
      MAX_EVENTS_PER_QUERY.to_double(),
    ),
    (QueryCalls, peak_cost.calls.to_double(), work_limit),
    (EmittedRows, peak_cost.emitted.to_double(), SCORE_ROWS.to_double()),
    (BlockReadBudget, total_reads.to_double(), @build.READ_LIMIT.to_double()),
    (QueryPasses, peak_cost.passes.to_double(), work_limit),
  ]
  let worst = for entry in limits; worst = None {
    let (budget, used, limit) = entry
    continue check_bound(worst, budget, used, limit)
  } nobreak {
    worst
  }
  if worst is Some({ detail, .. }) {
    let snapshot = match detail.budget {
      EventsPerBlock => peak.events
      QueryCalls => peak.calls
      EmittedRows => peak.emitted
      BlockReadBudget => peak.reads
      _ => peak.passes
    }
    let cycle_window = if image_view.is_arrangement() &&
      !snapshot.active.is_empty() {
      let spans = Array::makei(self.parts.length(), i => {
        image_view.occurrence(i).cycle_span(image_view)
      })
      Some(
        peak_cycle_window(
          spans,
          snapshot.active[:],
          snapshot.at,
          peak.eff_width,
        ),
      )
    } else {
      None
    }
    let heaviest = self.attribute_budget(
      detail.budget,
      snapshot,
      window,
      ticks,
      target,
      pool_voices,
      maxima,
    )
    let attributed = BudgetExceeded(
      budget=detail.budget,
      used?=detail.used,
      limit=detail.limit,
      window?=cycle_window,
      heaviest~,
    )
    match image_view.kind() {
      SinglePattern => raise OverLimit(PatternBudget(attributed))
      OneShotSong | RepeatingSong =>
        raise OverLimit(ArrangementBudget(attributed))
    }
  }
  if image_view.kind() is SinglePattern {
    let rank_table = image_view.rank_table(self.used)
    for i in 0..<rank_table.entry_count(image_view) {
      self.compare_words(
        rank_table.row(image_view, i).comparison_words(image_view),
      )
    }
  }
  let at = self.costing.at
  let size = self.used + 13 + keys.length()
  guard size <= @build.SLOT_WORDS else { raise OverLimit(ScoreCapacity(at)) }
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
  let live = self.target is LivePlayback
  self.stage = Finished
  self.stage = match stage {
    Resolve(input) => Write(Text(input.resolve()))
    Write(Text(tracked)) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Project(writer, tracked.score, writer.write_body(tracked, live~))
    }
    Write(Composed(composed)) => {
      let writer : ScoreWriter = { words: self.buffer, used: 0, }
      Rank(
        writer,
        writer.write_composed(composed, live~),
        0,
        Some(composed.info),
      )
    }
    Project(writer, score, nodes) =>
      Rank(
        writer,
        writer.project_score(score, nodes, live~),
        score.body_at,
        Some(score.info),
      )
    Rank(writer, music, at, info) => {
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
        info,
      }
      if ScoreImage(self.buffer).has_empty_arrangement() {
        Seal(audit)
      } else {
        Measure(audit)
      }
    }
    Measure(audit) => {
      let finished = audit.measure(self.window, self.ticks, self.target) catch {
        OverLimit(PatternBudget(detail)) if ScoreImage(self.buffer).is_arrangement() =>
          raise OverLimit(ArrangementBudget(detail))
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
          self.pool_voices,
          self.target,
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
  pool_voices~ : FixedArray[Int32] = [],
) -> ScoreJob {
  score_job(Resolve(input), window, hz, keys, pool_voices~)
}

///|
fn score_job(
  stage : ScoreStage,
  window : @pattern.QueryWindow,
  hz : Int32,
  keys : FixedArray[FixedArray[@control.Control]],
  pool_voices~ : FixedArray[Int32] = [],
  target~ : CompileTarget = LivePlayback,
) -> ScoreJob {
  guard hz > 0 && hz <= 384000 else { abort("invalid playback format") }
  {
    stage,
    window,
    keys,
    pool_voices,
    ticks: 240000L * hz.to_int64(),
    buffer: FixedArray::make(SCORE_WORDS, 0),
    target,
  }
}
