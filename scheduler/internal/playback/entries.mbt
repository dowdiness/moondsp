///|
/// What one entry plays: a pattern's loop or a song occurrence. Each kind
/// places its edits and clips its queries itself, so the entry states below
/// have no per-kind branches.
priv trait Entry {
  fn key(Self) -> String
  /// Whether `other` is this material, placed alike, with the same content.
  fn same(Self, Self) -> Bool
  /// Whether `other` spans the same time as this material.
  fn same_span(Self, Self) -> Bool
  /// Whether `other`, placed like this material, plays nothing.
  fn idle(Self, Self) -> Bool
  fn ended_by(Self, @pattern.Rational) -> Bool
  /// Where this material starts playing, and its origin when it starts there.
  fn start(Self) -> @pattern.Rational
  /// The first boundary at or after `now` at which this material, playing
  /// from `origin`, can hand over; `None` when it has none left.
  fn next_entry(Self, @pattern.Rational, @pattern.Rational) -> @pattern.Rational?
  /// This material accepted at `now`, when none of it has played yet.
  fn arriving(Self, @pattern.Rational) -> EntryState[Self]
  /// `self`, resubmitted unchanged for `playing`, keeping what entering did
  /// to `playing`.
  fn kept(Self, Self) -> Self
  /// `replacement` placed for `current`'s boundary `due`, as it enters, with
  /// its origin; `None` when it would start on a tick no clock reaches.
  fn entering(
    Self,
    @pattern.Rational,
    Self,
    @pattern.Rational,
    @transport.TickGrid,
  ) -> (Self, @pattern.Rational)?
  /// Whether `replacement` would join midway at `current`'s boundary `due`,
  /// so `current` must finish first and `replacement` is skipped.
  fn joins_late(Self, Self, @pattern.Rational) -> Bool
  /// The part of `arc` this material can play in.
  fn clip(Self, @pattern.TimeSpan) -> @pattern.TimeSpan
  /// Events of this material, playing from `origin`, over `arc` measured from
  /// `origin`.
  fn query_sourced(Self, @pattern.Rational, @pattern.TimeSpan) -> Array[
    PlaybackSourcedEvent,
  ]
}

///|
/// One entry of a pattern: it loops its period from cycle zero, forever.
priv struct LoopEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  period : @pattern.Period
  pattern : @pattern.PlaybackPattern[@score.ScoreEvent]
  index : Int32
  /// How long after its origin the material entered; its one-shot signals
  /// start there (ADR-0025).
  delay : @pattern.Rational
}

///|
/// This material entered `delay` after its origin: its one-shot signals
/// start at its entry (ADR-0025).
fn LoopEntry::entered(self : LoopEntry, delay : @pattern.Rational) -> LoopEntry {
  guard delay.num != 0L else { return self }
  let pattern = self.pattern.entered(delay)
  { ..self, body: pattern.entries()[self.index], pattern, delay, }
}

///|
/// A named function, not a lambda, so a query constructs no closure.
fn pattern_event(
  event : @pattern.Event[@score.ScoreEvent],
  path : @pattern.PatternNodePath,
  controls : @pattern.Controls,
  source : @pattern.EventWithOrigin[@score.ScoreEvent]?,
) -> PlaybackSourcedEvent {
  { event, origin: @model.VoiceOrigin::Pattern(path), source, controls, }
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
impl Entry for LoopEntry with fn idle(self, other) {
  self.period == other.period &&
  @pattern.Pat::silence().slow(other.period.scale()).same_content(other.body)
}

///|
impl Entry for LoopEntry with fn ended_by(_, _) {
  false
}

///|
impl Entry for LoopEntry with fn start(_) {
  zero
}

///|
impl Entry for LoopEntry with fn next_entry(self, origin, now) {
  Some(next_boundary(zero, origin, self.period, now))
}

///|
impl Entry for LoopEntry with fn arriving(self, now) {
  let due = next_boundary(zero, zero, self.period, now)
  Entering(self.entered(due), zero, due)
}

///|
impl Entry for LoopEntry with fn kept(self, playing) {
  self.entered(playing.delay)
}

///|
/// A replacement with another period starts its cycle on the first tick at
/// or after `due`, so live edits never widen the positions playback computes.
impl Entry for LoopEntry with fn entering(
  current,
  origin,
  replacement,
  due,
  grid,
) {
  if replacement.body.entry_period() != current.body.entry_period() {
    grid.at_or_after(due).map(tick => (replacement, tick))
  } else {
    Some((replacement.entered(due - origin), origin))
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
impl Entry for LoopEntry with fn query_sourced(self, origin, arc) {
  self.pattern.query_for_entry(
    self.index,
    arc,
    at=@pattern.Placement(origin~),
    pattern_event,
  )
}

///|
/// How a song occurrence's material plays between its start and its end.
#derive(Eq)
priv enum OccurrenceClock {
  Repeats(@pattern.Period, @pattern.Rational)
  Once(@pattern.Rational)
}

///|
fn OccurrenceClock::end_(self : OccurrenceClock) -> @pattern.Rational {
  match self {
    Repeats(_, end_) | Once(end_) => end_
  }
}

///|
/// One layer entry of a song occurrence. It keeps its one-shot signals on
/// its section's clock, so entering changes nothing (ADR-0025).
priv struct OccurrenceEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  start : @pattern.Rational
  clock : OccurrenceClock
  content : @pattern.PlaybackPattern[@score.ScoreEvent]
  index : Int32
  section : @pattern.Placement
  /// Built once per entry, so a query constructs no closure.
  each : (
    @pattern.Event[@score.ScoreEvent],
    @pattern.PatternNodePath,
    @pattern.Controls,
    @pattern.EventWithOrigin[@score.ScoreEvent]?,
  ) -> PlaybackSourcedEvent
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
impl Entry for OccurrenceEntry with fn idle(self, other) {
  guard self.start == other.start && self.clock == other.clock else {
    return false
  }
  match other.clock {
    Repeats(period, _) =>
      @pattern.Pat::silence().slow(period.scale()).same_content(other.body)
    Once(_) => false
  }
}

///|
impl Entry for OccurrenceEntry with fn ended_by(self, now) {
  self.clock.end_() <= now
}

///|
impl Entry for OccurrenceEntry with fn start(self) {
  self.start
}

///|
impl Entry for OccurrenceEntry with fn next_entry(self, origin, now) {
  match self.clock {
    Repeats(period, end_) => {
      let due = next_boundary(self.start, origin, period, now)
      if due < end_ {
        Some(due)
      } else {
        None
      }
    }
    Once(_) if now > self.start => None
    Once(_) => Some(self.start)
  }
}

///|
/// An occurrence already in progress cannot be represented as Entering and
/// therefore never joins midway.
impl Entry for OccurrenceEntry with fn arriving(self, now) {
  if self.clock.end_() <= now || now > self.start {
    Skipped(self)
  } else {
    Entering(self, self.start, self.start)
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
    Some((replacement, replacement.start))
  } else if replacement.body.entry_period() != current.body.entry_period() {
    grid.at_or_after(due).map(tick => (replacement, tick))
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
impl Entry for OccurrenceEntry with fn query_sourced(self, origin, arc) {
  let content_arc = self.section.local_span(
    @pattern.TimeSpan(arc.begin + self.start, arc.end_ + self.start),
  )
  self.content.query_for_entry(
    self.index,
    content_arc,
    at=@pattern.Placement(origin=origin - self.start),
    within=self.section,
    self.each,
  )
}

///|
/// The first boundary at or after `now` of a material that starts at `start`
/// and repeats `period` from `origin`.
fn next_boundary(
  start : @pattern.Rational,
  origin : @pattern.Rational,
  period : @pattern.Period,
  now : @pattern.Rational,
) -> @pattern.Rational {
  guard now > start else { return start }
  let period = period.cycles()
  let relative = (now - origin) / period
  let floor = relative.floor()
  let cycle = if relative == @pattern.Rational(floor, 1L) {
    floor
  } else {
    floor + 1L
  }
  origin + period * @pattern.Rational(cycle, 1L)
}

///|
/// One spec per canonical entry of a pattern, in `Pat::entries` order.
fn[S] loop_entries(
  pattern : @pattern.LoopingPattern[S, @score.ScoreEvent],
) -> Array[LoopEntry] {
  let playback = pattern.playback()
  pattern
  .entries()
  .mapi((index, entry) => {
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
/// One spec per canonical song entry, in the song's entry order. Each
/// section content becomes a playback pattern once, not per query.
fn[C : @song.SongContent] occurrence_entries(
  song : @song.Song[C],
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
      content: entry.content().playback(),
      index: entry.content_entry(),
      section: entry.placement(),
      each: (event, _, controls, source) => PlaybackSourcedEvent::{
        event,
        origin,
        source,
        controls,
      },
    }
  })
}

///|
/// A transition always carries the material that is currently audible (when
/// there is one) and a boundary that has already been proven safe.
priv struct EntryEdit[S] {
  replacement : S
  /// Where the current material stops and the replacement enters.
  due : @pattern.Rational
  /// The replacement's origin.
  origin : @pattern.Rational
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
  Entering(S, @pattern.Rational, @pattern.Rational)
  Current(S, @pattern.Rational)
  Switching(S, @pattern.Rational, EntryEdit[S])
  Stopping(S, @pattern.Rational, @pattern.Rational)
  Retained(S, @pattern.Rational, DeferredEdit[S])
  Finishing(S, @pattern.Rational, @pattern.Rational, S)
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
fn[S : Entry] start_entries(specs : Array[S]) -> Array[EntryState[S]] {
  specs.map(spec => Current(spec, spec.start()))
}

///|
/// Preserve a proven exit only when it cannot enter a moved finite occurrence
/// after that occurrence's authored start.
fn[S : Entry] plan_change(
  current : S,
  origin : @pattern.Rational,
  due : @pattern.Rational,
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
/// This entry once `replacement`, the spec with its key in the next
/// snapshot, is accepted at `now`; `None` when the entry goes.
fn[S : Entry] EntryState::reconciled(
  self : EntryState[S],
  replacement : S?,
  now : @pattern.Rational,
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
          match material.next_entry(origin, now) {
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
        Some(spec) if material.idle(spec) => None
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
  now : @pattern.Rational,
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
  now : @pattern.Rational,
) -> Unit {
  let mut kept = 0
  for index in 0..<entries.length() {
    if entries[index].settled(now) is Some(settled) {
      entries[kept] = settled
      kept += 1
    }
  }
  entries.truncate(kept)
}

///|
fn[S : Entry] EntryState::settled(
  self : EntryState[S],
  now : @pattern.Rational,
) -> EntryState[S]? {
  match self {
    Skipped(_) => Some(self)
    Current(material, _) if material.ended_by(now) => None
    Current(_, _) => Some(self)
    Retained(material, _, edit) =>
      if material.ended_by(now) {
        match edit {
          Replace(spec) => Some(Skipped(spec))
          Remove => None
        }
      } else {
        Some(self)
      }
    Entering(material, origin, due) =>
      if material.ended_by(now) {
        Some(Skipped(material))
      } else if due <= now {
        Some(Current(material, origin))
      } else {
        Some(self)
      }
    Switching(_, _, { replacement: spec, due, origin, }) =>
      if due > now {
        Some(self)
      } else if spec.ended_by(now) {
        None
      } else {
        Some(Current(spec, origin))
      }
    Stopping(material, _, due) =>
      if due <= now || material.ended_by(now) {
        None
      } else {
        Some(self)
      }
    Finishing(_, _, due, skipped) =>
      if due <= now {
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
fn[S : Entry] append_entry_segment(
  result : Array[PlaybackSourcedEvent],
  spec : S,
  origin : @pattern.Rational,
  arc : @pattern.TimeSpan,
) -> Unit {
  let arc = spec.clip(arc)
  guard arc.begin < arc.end_ else { return }
  let local_arc = @pattern.TimeSpan(arc.begin - origin, arc.end_ - origin)
  result.append(spec.query_sourced(origin, local_arc))
}

///|
/// `arc` from `begin` on, or nothing when it ends first.
fn from(
  arc : @pattern.TimeSpan,
  begin : @pattern.Rational,
) -> @pattern.TimeSpan {
  @pattern.TimeSpan(if begin > arc.begin { begin } else { arc.begin }, arc.end_)
}

///|
/// `arc` up to `end_`.
fn until(
  arc : @pattern.TimeSpan,
  end_ : @pattern.Rational,
) -> @pattern.TimeSpan {
  @pattern.TimeSpan(arc.begin, if end_ < arc.end_ { end_ } else { arc.end_ })
}

///|
/// Split proven transition boundaries without allocating segment arrays.
/// Skipped occurrences have no query behavior.
fn[S : Entry] query_sourced_entries(
  entries : Array[EntryState[S]],
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] {
  let result : Array[PlaybackSourcedEvent] = []
  for entry in entries {
    match entry {
      Current(material, origin) | Retained(material, origin, _) =>
        append_entry_segment(result, material, origin, arc)
      Entering(material, origin, due) =>
        append_entry_segment(result, material, origin, from(arc, due))
      Switching(
        material,
        origin,
        { replacement: spec, due, origin: next_origin, },
      ) => {
        append_entry_segment(result, material, origin, until(arc, due))
        append_entry_segment(result, spec, next_origin, from(arc, due))
      }
      Stopping(material, origin, due) | Finishing(material, origin, due, _) =>
        append_entry_segment(result, material, origin, until(arc, due))
      Skipped(_) => ()
    }
  }
  result
}
