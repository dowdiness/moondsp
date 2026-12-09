///|
priv trait Entry {
  fn key(Self) -> String
  fn same(Self, Self) -> Bool
  fn same_span(Self, Self) -> Bool
  fn ended_by_fraction(Self, Int64, Int64) -> Bool
  fn overlaps_fraction(Self, Int64, Int64, Int64, Int64) -> Bool
  fn start(Self) -> @time.Rational
  fn next_entry(Self, @time.Rational, @time.Rational) -> @time.Rational?
  fn arriving(Self, @time.Rational) -> EntryState[Self]
  fn kept(Self, Self) -> Self
  fn entering(Self, Origin, Self, @time.Rational, @transport.TickGrid) -> (
    Self,
    Origin,
  )?
  fn joins_late(Self, Self, @time.Rational) -> Bool
  fn clip(Self, @pattern.TimeSpan) -> @pattern.TimeSpan
  fn query_sourced_into(
    Self,
    @time.Rational,
    @pattern.TimeSpan,
    Bool,
    @pattern.TimeSpan?,
    Array[PlaybackSourcedEvent],
  ) -> Unit
}

///|
priv enum Origin {
  Start
  At(@transport.Tick)
}

///|
fn[S : Entry] Origin::position(self : Origin, material : S) -> @time.Rational {
  match self {
    Start => material.start()
    At(tick) => tick.0.0
  }
}

///|
priv enum PlaybackSource {
  Untracked(@pattern.PlaybackPattern[@score.ScoreEvent, Unit])
  Tracked(@pattern.PlaybackPattern[@score.ScoreEvent, @pattern.EventOrigin])
}

///|
fn PlaybackSource::entries(
  self : PlaybackSource,
) -> Array[@pattern.Pat[@score.ScoreEvent]] {
  match self {
    Untracked(pattern) => pattern.entries()
    Tracked(pattern) => pattern.entries()
  }
}

///|
fn PlaybackSource::entered(
  self : PlaybackSource,
  delay : @time.Rational,
) -> PlaybackSource {
  match self {
    Untracked(pattern) => Untracked(pattern.entered(delay))
    Tracked(pattern) => Tracked(pattern.entered(delay))
  }
}

///|
priv struct LoopEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  period : @pattern.Period
  pattern : PlaybackSource
  index : Int32
  delay : @time.Rational
}

///|
/// This material entered `delay` after its origin: its one-shot signals
/// start at its entry (ADR-0025).
fn LoopEntry::entered(self : LoopEntry, delay : @time.Rational) -> LoopEntry {
  guard delay.num != 0L else { return self }
  let pattern = self.pattern.entered(delay)
  { ..self, body: pattern.entries()[self.index], pattern, delay, }
}

///|
/// Named functions, not lambdas, so a query constructs no closure.
fn untracked_pattern_event(
  event : @pattern.Event[@score.ScoreEvent],
  path : @pattern.PatternNodePath,
  controls : @pattern.Controls,
  _origin : Unit,
) -> PlaybackSourcedEvent {
  { event, origin: @model.VoiceOrigin::Pattern(path), source: None, controls, }
}

///|
fn tracked_pattern_event(
  event : @pattern.Event[@score.ScoreEvent],
  path : @pattern.PatternNodePath,
  controls : @pattern.Controls,
  source : @pattern.EventWithOrigin[@score.ScoreEvent],
) -> PlaybackSourcedEvent {
  {
    event,
    origin: @model.VoiceOrigin::Pattern(path),
    source: Some(source),
    controls,
  }
}

///|
impl Entry for LoopEntry with fn key(self) {
  self.key
}

///|
impl Entry for LoopEntry with fn same(self, other) {
  self.period == other.period && self.body.same_content(other.body)
}

///|
impl Entry for LoopEntry with fn same_span(_, _) {
  true
}

///|
impl Entry for LoopEntry with fn ended_by_fraction(_, _, _) {
  false
}

///|
impl Entry for LoopEntry with fn overlaps_fraction(_, _, _, end_num, _) {
  end_num > 0L
}

///|
impl Entry for LoopEntry with fn start(_) {
  zero
}

///|
impl Entry for LoopEntry with fn next_entry(self, origin, now) {
  next_boundary(zero, origin, self.period, now)
}

///|
impl Entry for LoopEntry with fn arriving(self, now) {
  match next_boundary(zero, zero, self.period, now) {
    Some(due) => Entering(self.entered(due), Start, due)
    None => Skipped(self)
  }
}

///|
impl Entry for LoopEntry with fn kept(self, playing) {
  self.entered(playing.delay)
}

///|
impl Entry for LoopEntry with fn entering(
  current,
  origin,
  replacement,
  due,
  grid,
) {
  if replacement.body.entry_period() != current.body.entry_period() {
    grid.at_or_after(due).map(tick => (replacement, At(tick)))
  } else {
    due
    .checked_sub(origin.position(current))
    .map(delay => (replacement.entered(delay), origin))
  }
}

///|
impl Entry for LoopEntry with fn joins_late(_, _, _) {
  false
}

///|
impl Entry for LoopEntry with fn clip(_, arc) {
  if arc.begin < zero {
    @pattern.TimeSpan(zero, arc.end_)
  } else {
    arc
  }
}

///|
impl Entry for LoopEntry with fn query_sourced_into(
  self,
  origin,
  arc,
  onsets_only,
  onset_arc,
  out,
) {
  match self.pattern {
    Untracked(pattern) =>
      pattern.query_for_entry_into(
        self.index,
        arc,
        at=@pattern.Placement(origin~),
        onsets_only~,
        onset_arc?,
        untracked_pattern_event,
        out,
      )
    Tracked(pattern) =>
      pattern.query_tracked_for_entry_into(
        self.index,
        arc,
        at=@pattern.Placement(origin~),
        onsets_only~,
        onset_arc?,
        tracked_pattern_event,
        out,
      )
  }
}

///|
#derive(Eq)
priv enum OccurrenceClock {
  Repeats(@pattern.Period, @time.Rational)
  Once(@time.Rational)
}

///|
fn OccurrenceClock::end_(self : OccurrenceClock) -> @time.Rational {
  match self {
    Repeats(_, end_) | Once(end_) => end_
  }
}

///|
priv enum OccurrenceSource {
  Untracked(
    @pattern.PlaybackPattern[@score.ScoreEvent, Unit],
    (
      @pattern.Event[@score.ScoreEvent],
      @pattern.PatternNodePath,
      @pattern.Controls,
      Unit,
    ) -> PlaybackSourcedEvent,
  )
  Tracked(
    @pattern.PlaybackPattern[@score.ScoreEvent, @pattern.EventOrigin],
    (
      @pattern.Event[@score.ScoreEvent],
      @pattern.PatternNodePath,
      @pattern.Controls,
      @pattern.EventWithOrigin[@score.ScoreEvent],
    ) -> PlaybackSourcedEvent,
  )
}

///|
priv struct OccurrenceEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  start : @time.Rational
  clock : OccurrenceClock
  content : OccurrenceSource
  index : Int32
  section : @pattern.Placement
}

///|
impl Entry for OccurrenceEntry with fn key(self) {
  self.key
}

///|
impl Entry for OccurrenceEntry with fn same(self, other) {
  self.start == other.start &&
  self.clock == other.clock &&
  self.body.same_content(other.body)
}

///|
impl Entry for OccurrenceEntry with fn same_span(self, other) {
  self.start == other.start && self.clock.end_() == other.clock.end_()
}

///|
impl Entry for OccurrenceEntry with fn ended_by_fraction(self, num, den) {
  self.clock.end_().compare_fraction(num, den) <= 0
}

///|
impl Entry for OccurrenceEntry with fn overlaps_fraction(
  self,
  num,
  den,
  end_num,
  end_den,
) {
  self.start.compare_fraction(end_num, end_den) < 0 &&
  self.clock.end_().compare_fraction(num, den) > 0
}

///|
impl Entry for OccurrenceEntry with fn start(self) {
  self.start
}

///|
impl Entry for OccurrenceEntry with fn next_entry(self, origin, now) {
  match self.clock {
    Repeats(period, end_) =>
      next_boundary(self.start, origin, period, now).bind(due => {
        if due < end_ {
          Some(due)
        } else {
          None
        }
      })
    Once(_) if now > self.start => None
    Once(_) => Some(self.start)
  }
}

///|
impl Entry for OccurrenceEntry with fn arriving(self, now) {
  if self.clock.end_() <= now || now > self.start {
    Skipped(self)
  } else {
    Entering(self, Start, self.start)
  }
}

///|
impl Entry for OccurrenceEntry with fn kept(self, _) {
  self
}

///|
impl Entry for OccurrenceEntry with fn entering(
  current,
  origin,
  replacement,
  due,
  grid,
) {
  if replacement.start != current.start {
    Some((replacement, Start))
  } else if replacement.body.entry_period() != current.body.entry_period() {
    grid.at_or_after(due).map(tick => (replacement, At(tick)))
  } else {
    Some((replacement, origin))
  }
}

///|
impl Entry for OccurrenceEntry with fn joins_late(current, replacement, due) {
  replacement.start != current.start && replacement.start < due
}

///|
impl Entry for OccurrenceEntry with fn clip(self, arc) {
  let end_ = self.clock.end_()
  @pattern.TimeSpan(
    if arc.begin < self.start {
      self.start
    } else {
      arc.begin
    },
    if end_ < arc.end_ {
      end_
    } else {
      arc.end_
    },
  )
}

///|
/// Entry segments already clip `arc` to the occurrence.
impl Entry for OccurrenceEntry with fn query_sourced_into(
  self,
  origin,
  arc,
  onsets_only,
  onset_arc,
  out,
) {
  guard arc.begin.checked_add(self.start) is Some(begin) &&
    arc.end_.checked_add(self.start) is Some(end_) &&
    origin.checked_sub(self.start) is Some(rel_origin) &&
    self.section.checked_local_span(@pattern.TimeSpan(begin, end_))
    is Some(content_arc) else {
    return
  }
  let content_onset_arc = match onset_arc {
    Some(window) => {
      guard window.begin.checked_add(self.start) is Some(w_begin) &&
        window.end_.checked_add(self.start) is Some(w_end) &&
        self.section.checked_local_span(@pattern.TimeSpan(w_begin, w_end))
        is Some(local_window) else {
        return
      }
      Some(local_window)
    }
    None => None
  }
  match self.content {
    Untracked(pattern, each) =>
      pattern.query_for_entry_into(
        self.index,
        content_arc,
        at=@pattern.Placement(origin=rel_origin),
        within=self.section,
        onsets_only~,
        onset_arc?=content_onset_arc,
        each,
        out,
      )
    Tracked(pattern, each) =>
      pattern.query_tracked_for_entry_into(
        self.index,
        content_arc,
        at=@pattern.Placement(origin=rel_origin),
        within=self.section,
        onsets_only~,
        onset_arc?=content_onset_arc,
        each,
        out,
      )
  }
}

///|
fn next_boundary(
  start : @time.Rational,
  origin : @time.Rational,
  period : @pattern.Period,
  now : @time.Rational,
) -> @time.Rational? {
  guard now > start else { return Some(start) }
  let period = period.cycles()
  guard now.checked_sub(origin).bind(diff => diff.checked_div(period))
    is Some(relative) else {
    return None
  }
  let floor = relative.floor()
  let cycle = if relative == @time.Rational(floor, 1L) {
    floor
  } else {
    if floor == 9223372036854775807L {
      return None
    }
    floor + 1L
  }
  period
  .checked_mul(@time.Rational(cycle, 1L))
  .bind(offset => origin.checked_add(offset))
}

///|
/// One spec per canonical entry of a pattern, in `Pat::entries` order.
fn loop_entries_with_source(
  entries : Array[(@pattern.Pat[@score.ScoreEvent], @pattern.Period)],
  playback : PlaybackSource,
) -> Array[LoopEntry] {
  entries.mapi((index, entry) => {
    let (body, period) = entry
    {
      key: body.entry_key(),
      body,
      period,
      pattern: playback,
      index,
      delay: zero,
    }
  })
}

///|
fn loop_entries_untracked(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, Unit],
) -> Array[LoopEntry] {
  loop_entries_with_source(pattern.entries(), Untracked(pattern.playback()))
}

///|
fn loop_entries_tracked(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, @pattern.EventOrigin],
) -> Array[LoopEntry] {
  loop_entries_with_source(pattern.entries(), Tracked(pattern.playback()))
}

///|
/// One spec per canonical song entry, in the song's entry order. Each
/// section content becomes a playback pattern once, not per query.
fn[C : @song.SongContent] occurrence_entries_with_source(
  song : @song.Song[C],
  make_source : (C, @model.VoiceOrigin) -> OccurrenceSource,
) -> Array[OccurrenceEntry] {
  song
  .entries()
  .map(entry => {
    // Layer identity, not stack position, keys an entry within its occurrence.
    let occurrence = entry.origin().occurrence().value()
    let layer = entry.origin().layer().value()
    let origin = @model.VoiceOrigin::Song(entry.origin())
    {
      key: "\{occurrence.length()}:\{occurrence}/\{layer.length()}:\{layer}/" +
      entry.body().entry_key(),
      body: entry.body(),
      start: entry.start(),
      clock: match entry.body().entry_period() {
        Some(period) => Repeats(period, entry.end_())
        None => Once(entry.end_())
      },
      content: make_source(entry.content(), origin),
      index: entry.content_entry(),
      section: entry.placement(),
    }
  })
}

///|
fn occurrence_entries_untracked(
  song : @song.Song[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]],
) -> Array[OccurrenceEntry] {
  occurrence_entries_with_source(song, (content, origin) => {
    Untracked(content.playback(), (event, _, controls, _) => PlaybackSourcedEvent::{
      event,
      origin,
      source: None,
      controls,
    })
  })
}

///|
fn occurrence_entries_tracked(
  song : @song.Song[@pattern.TrackedPatternSnapshot[@score.ScoreEvent]],
) -> Array[OccurrenceEntry] {
  occurrence_entries_with_source(song, (content, origin) => {
    Tracked(content.playback(), (event, _, controls, source) => PlaybackSourcedEvent::{
      event,
      origin,
      source: Some(source),
      controls,
    })
  })
}

///|
/// A transition always carries the material that is currently audible (when
/// there is one) and a boundary that has already been proven safe.
priv struct EntryEdit[S] {
  replacement : S
  due : @time.Rational
  origin : Origin
}

///|
priv enum DeferredEdit[S] {
  Replace(S)
  Remove
}

///|
fn[S] deferred_edit(spec : S?) -> DeferredEdit[S] {
  match spec {
    Some(spec) => Replace(spec)
    None => Remove
  }
}

///|
/// Exclusive runtime states. Entering has no current material: it is a
/// reservation for a future boundary. Switching and stopping retain the
/// actual current material until their proven boundary.
priv enum EntryState[S] {
  Entering(S, Origin, @time.Rational)
  Current(S, Origin)
  Switching(S, Origin, EntryEdit[S])
  Stopping(S, Origin, @time.Rational)
  Retained(S, Origin, DeferredEdit[S])
  Finishing(S, Origin, @time.Rational, S)
  Skipped(S)
}

///|
fn[S] EntryState::material(self : EntryState[S]) -> S {
  match self {
    Entering(material, _, _)
    | Current(material, _)
    | Switching(material, _, _)
    | Stopping(material, _, _)
    | Retained(material, _, _)
    | Finishing(material, _, _, _)
    | Skipped(material) => material
  }
}

///|
fn[S] start_entries(specs : Array[S]) -> Array[EntryState[S]] {
  specs.map(spec => Current(spec, Start))
}

///|
/// Preserve a proven exit only when it cannot enter a moved finite occurrence
/// after that occurrence's authored start.
fn[S : Entry] plan_change(
  current : S,
  origin : Origin,
  due : @time.Rational,
  replacement : S?,
  grid : @transport.TickGrid,
) -> EntryState[S] {
  match replacement {
    None => Stopping(current, origin, due)
    Some(spec) if current.joins_late(spec, due) =>
      Finishing(current, origin, due, spec)
    Some(spec) =>
      match current.entering(origin, spec, due, grid) {
        Some((spec, next_origin)) =>
          Switching(current, origin, {
            replacement: spec,
            due,
            origin: next_origin,
          })
        None => Retained(current, origin, Replace(spec))
      }
  }
}

///|
fn[S : Entry] EntryState::reconciled(
  self : EntryState[S],
  replacement : S?,
  now : @time.Rational,
  grid : @transport.TickGrid,
) -> EntryState[S]? {
  let unchanged = (playing : S) => {
    match replacement {
      Some(spec) if playing.same(spec) => Some(spec.kept(playing))
      _ => None
    }
  }
  match self {
    Current(material, origin) | Retained(material, origin, _) =>
      match unchanged(material) {
        Some(spec) => Some(Current(spec, origin))
        None =>
          match material.next_entry(origin.position(material), now) {
            Some(due) =>
              Some(plan_change(material, origin, due, replacement, grid))
            None => Some(Retained(material, origin, deferred_edit(replacement)))
          }
      }
    Switching(material, origin, { due, .. })
    | Stopping(material, origin, due)
    | Finishing(material, origin, due, _) =>
      match unchanged(material) {
        Some(spec) => Some(Current(spec, origin))
        None => Some(plan_change(material, origin, due, replacement, grid))
      }
    Entering(material, origin, due) =>
      match replacement {
        None => None
        Some(spec) if !material.same_span(spec) => Some(spec.arriving(now))
        Some(spec) =>
          match material.entering(origin, spec, due, grid) {
            Some((spec, origin)) => Some(Entering(spec, origin, due))
            None => Some(Skipped(spec))
          }
      }
    Skipped(material) =>
      match replacement {
        None => None
        Some(spec) if material.same(spec) => Some(Skipped(spec))
        Some(spec) => Some(spec.arriving(now))
      }
  }
}

///|
/// Each target keeps at most one current and one boundary-proven replacement.
/// Later edits replace the payload while retaining the proven boundary.
fn[S : Entry] reconcile_entries(
  next : Array[S],
  current : Array[EntryState[S]],
  now : @time.Rational,
  grid : @transport.TickGrid,
) -> Array[EntryState[S]] {
  let remaining : Map[String, S] = Map([])
  for spec in next {
    remaining[spec.key()] = spec
  }
  let result : Array[EntryState[S]] = []
  for entry in current {
    let key = entry.material().key()
    let replacement = remaining.get(key)
    remaining.remove(key)
    if entry.reconciled(replacement, now, grid) is Some(state) {
      result.push(state)
    }
  }
  for spec in next {
    guard remaining.contains(spec.key()) else { continue }
    result.push(spec.arriving(now))
  }
  result
}

///|
fn[S : Entry] settle_entries(
  entries : Array[EntryState[S]],
  now : @time.Rational,
) -> Unit {
  settle_entries_fraction(entries, now.num, now.den)
}

///|
fn[S : Entry] settle_entries_fraction(
  entries : Array[EntryState[S]],
  num : Int64,
  den : Int64,
) -> Unit {
  let mut kept = 0
  for index in 0..<entries.length() {
    if entries[index].settled_fraction(num, den) is Some(settled) {
      entries[kept] = settled
      kept += 1
    }
  }
  entries.truncate(kept)
}

///|
fn[S : Entry] EntryState::settled_fraction(
  self : EntryState[S],
  num : Int64,
  den : Int64,
) -> EntryState[S]? {
  match self {
    Skipped(_) => Some(self)
    Current(material, _) if material.ended_by_fraction(num, den) => None
    Current(_, _) => Some(self)
    Retained(material, _, edit) =>
      if material.ended_by_fraction(num, den) {
        match edit {
          Replace(spec) => Some(Skipped(spec))
          Remove => None
        }
      } else {
        Some(self)
      }
    Entering(material, origin, due) =>
      if material.ended_by_fraction(num, den) {
        Some(Skipped(material))
      } else if due.compare_fraction(num, den) <= 0 {
        Some(Current(material, origin))
      } else {
        Some(self)
      }
    Switching(_, _, { replacement: spec, due, origin, }) =>
      if due.compare_fraction(num, den) > 0 {
        Some(self)
      } else if spec.ended_by_fraction(num, den) {
        None
      } else {
        Some(Current(spec, origin))
      }
    Stopping(material, _, due) =>
      if due.compare_fraction(num, den) <= 0 ||
        material.ended_by_fraction(num, den) {
        None
      } else {
        Some(self)
      }
    Finishing(_, _, due, skipped) =>
      if due.compare_fraction(num, den) <= 0 {
        Some(Skipped(skipped))
      } else {
        Some(self)
      }
  }
}

///|
fn[S] EntryState::has_pending(self : EntryState[S]) -> Bool {
  match self {
    Entering(_, _, _)
    | Switching(_, _, _)
    | Stopping(_, _, _)
    | Finishing(_, _, _, _) => true
    Current(_, _) | Retained(_, _, _) | Skipped(_) => false
  }
}

///|
fn[S] EntryState::is_skipped(self : EntryState[S]) -> Bool {
  self is Skipped(_) ||
  self is Finishing(_, _, _, _) ||
  self is Retained(_, _, Replace(_))
}

///|
fn[S : Entry] append_entry_segment_into(
  result : Array[PlaybackSourcedEvent],
  spec : S,
  origin : Origin,
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
  block_arc : @pattern.TimeSpan,
) -> Unit {
  let origin_pos = origin.position(spec)
  let clipped = spec.clip(arc)
  guard clipped.begin < clipped.end_ else { return }
  let local_arc = if origin_pos.num == 0L {
    clipped
  } else {
    guard clipped.begin.checked_sub(origin_pos) is Some(begin) &&
      clipped.end_.checked_sub(origin_pos) is Some(end_) else {
      return
    }
    @pattern.TimeSpan(begin, end_)
  }
  let onset_arc = if !onsets_only || physical_equal(clipped, block_arc) {
    None
  } else if origin_pos.num == 0L {
    Some(block_arc)
  } else {
    guard block_arc.begin.checked_sub(origin_pos) is Some(w_begin) &&
      block_arc.end_.checked_sub(origin_pos) is Some(w_end) else {
      return
    }
    Some(@pattern.TimeSpan(w_begin, w_end))
  }
  spec.query_sourced_into(origin_pos, local_arc, onsets_only, onset_arc, result)
}

///|
fn from(arc : @pattern.TimeSpan, begin : @time.Rational) -> @pattern.TimeSpan {
  if begin > arc.begin {
    @pattern.TimeSpan(begin, arc.end_)
  } else {
    arc
  }
}

///|
fn until(arc : @pattern.TimeSpan, end_ : @time.Rational) -> @pattern.TimeSpan {
  if end_ < arc.end_ {
    @pattern.TimeSpan(arc.begin, end_)
  } else {
    arc
  }
}

///|
/// Whether any non-skipped entry in `entries` can overlap `[num/den, end_num/end_den)`.
/// Allocates nothing.
fn[S : Entry] has_overlapping_entry(
  entries : Array[EntryState[S]],
  num : Int64,
  den : Int64,
  end_num : Int64,
  end_den : Int64,
) -> Bool {
  for entry in entries {
    match entry {
      Current(material, _) | Retained(material, _, _) =>
        if material.overlaps_fraction(num, den, end_num, end_den) {
          return true
        }
      Entering(material, _, due) =>
        if due.compare_fraction(end_num, end_den) < 0 &&
          material.overlaps_fraction(num, den, end_num, end_den) {
          return true
        }
      Switching(material, _, { replacement: spec, due, .. }) => {
        if due.compare_fraction(num, den) > 0 &&
          material.overlaps_fraction(num, den, end_num, end_den) {
          return true
        }
        if due.compare_fraction(end_num, end_den) < 0 &&
          spec.overlaps_fraction(num, den, end_num, end_den) {
          return true
        }
      }
      Stopping(material, _, due) | Finishing(material, _, due, _) =>
        if due.compare_fraction(num, den) > 0 &&
          material.overlaps_fraction(num, den, end_num, end_den) {
          return true
        }
      Skipped(_) => ()
    }
  }
  false
}

///|
/// Split proven transition boundaries without allocating segment arrays,
/// appending results directly into `result`.
/// Skipped occurrences have no query behavior.
fn[S : Entry] query_sourced_entries_into(
  entries : Array[EntryState[S]],
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
  result : Array[PlaybackSourcedEvent],
) -> Unit {
  for entry in entries {
    match entry {
      Current(material, origin) | Retained(material, origin, _) =>
        append_entry_segment_into(
          result, material, origin, arc, onsets_only, arc,
        )
      Entering(material, origin, due) =>
        append_entry_segment_into(
          result,
          material,
          origin,
          from(arc, due),
          onsets_only,
          arc,
        )
      Switching(
        material,
        origin,
        { replacement: spec, due, origin: next_origin, },
      ) => {
        append_entry_segment_into(
          result,
          material,
          origin,
          until(arc, due),
          onsets_only,
          arc,
        )
        append_entry_segment_into(
          result,
          spec,
          next_origin,
          from(arc, due),
          onsets_only,
          arc,
        )
      }
      Stopping(material, origin, due) | Finishing(material, origin, due, _) =>
        append_entry_segment_into(
          result,
          material,
          origin,
          until(arc, due),
          onsets_only,
          arc,
        )
      Skipped(_) => ()
    }
  }
}
