///|
/// What an entry plays and what it knows about where its events came from. It
/// is built once, where the kind of material is known, so the entry's own
/// operations have no per-kind branches.
priv struct EntryContent {
  /// The entry's body and content when the material entered `delay` after its
  /// origin (ADR-0025); `None` when entering changes nothing.
  entered : (@pattern.Rational) -> (
    @pattern.Pat[@score.ScoreEvent],
    EntryContent,
  )?
  /// The entry's events over `arc`, each with its tracked source if it has one.
  query_sourced : (EntrySpec, @pattern.Rational, @pattern.TimeSpan) -> Array[
    PlaybackSourcedEvent,
  ]
}

///|
fn pattern_content(
  pattern : @pattern.PlaybackPattern[@score.ScoreEvent],
  index : Int32,
) -> EntryContent {
  {
    entered: delay => {
      let pattern = pattern.entered(delay)
      Some((pattern.entries()[index], pattern_content(pattern, index)))
    },
    query_sourced: (_, origin, arc) => {
      pattern.query_for_entry(
        index,
        arc,
        at=@pattern.Placement(origin~),
        pattern_event,
      )
    },
  }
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
/// A song occurrence keeps its one-shot signals on its section's clock, so
/// entering changes nothing. Its event mapper is built once per entry.
fn[C] song_content(
  entry : @song.SongEntry[C],
  content : @pattern.PlaybackPattern[@score.ScoreEvent],
) -> EntryContent {
  let index = entry.content_entry()
  let section = entry.placement()
  let origin = @model.VoiceOrigin::Song(entry.origin())
  let each = (
    event : @pattern.Event[@score.ScoreEvent],
    _ : @pattern.PatternNodePath,
    controls : @pattern.Controls,
    source : @pattern.EventWithOrigin[@score.ScoreEvent]?,
  ) => PlaybackSourcedEvent::{ event, origin, source, controls, }
  {
    entered: _ => None,
    // Entry segments already clip `arc` to the occurrence.
    query_sourced: (spec, origin, arc) => {
      let content_arc = section.local_span(
        @pattern.TimeSpan(arc.begin + spec.start, arc.end_ + spec.start),
      )
      content.query_for_entry(
        index,
        content_arc,
        at=@pattern.Placement(origin=origin - spec.start),
        within=section,
        each,
      )
    },
  }
}

///|
/// The source is bound when preparing the material, never paired during playback.
priv struct EntrySpec {
  id : String
  body : @pattern.Pat[@score.ScoreEvent]
  start : @pattern.Rational
  clock : EntryClock
  source : EntryContent
  /// How long after its origin the material entered; its one-shot signals
  /// start there (ADR-0025).
  delay : @pattern.Rational
}

///|
fn EntrySpec::EntrySpec(
  id~ : String,
  body~ : @pattern.Pat[@score.ScoreEvent],
  start~ : @pattern.Rational,
  clock~ : EntryClock,
  source~ : EntryContent,
) -> EntrySpec {
  { id, body, start, clock, source, delay: @pattern.Rational::from_int(0), }
}

///|
#derive(Eq)
priv enum EntryClock {
  Loops(@pattern.Period)
  RepeatsUntil(@pattern.Period, @pattern.Rational)
  Once(@pattern.Rational)
}

///|
fn EntryClock::end_(self : EntryClock) -> @pattern.Rational? {
  match self {
    Loops(_) => None
    RepeatsUntil(_, end_) | Once(end_) => Some(end_)
  }
}

///|
fn EntryClock::ended_by(self : EntryClock, now : @pattern.Rational) -> Bool {
  match self {
    Loops(_) => false
    RepeatsUntil(_, end_) | Once(end_) => end_ <= now
  }
}

///|
fn EntrySpec::same_span(self : EntrySpec, other : EntrySpec) -> Bool {
  self.start == other.start && self.clock.end_() == other.clock.end_()
}

///|
/// This material entered `delay` after its origin: its one-shot signals
/// start at its entry (ADR-0025). A song occurrence keeps them on its
/// section's clock.
fn EntrySpec::entered(self : EntrySpec, delay : @pattern.Rational) -> EntrySpec {
  guard delay.num != 0L else { return self }
  match (self.source.entered)(delay) {
    Some((body, source)) => { ..self, body, source, delay, }
    None => self
  }
}

///|
/// `replacement` placed for its boundary `due`, entering there or at its
/// origin, whichever is later.
fn entering(
  current : EntrySpec,
  origin : @pattern.Rational,
  replacement : EntrySpec,
  due : @pattern.Rational,
  grid : @transport.TickGrid,
) -> (EntrySpec, @pattern.Rational) {
  let origin = replacement_origin(current, origin, replacement, due, grid)
  let enters = if origin > due { origin } else { due }
  (replacement.entered(enters - origin), origin)
}

///|
/// A transition always carries the material that is currently audible (when
/// there is one) and a boundary that has already been proven safe.
priv enum EntryEdit {
  /// The replacement, the boundary where the current material stops, and the
  /// replacement's origin.
  Replace(EntrySpec, @pattern.Rational, @pattern.Rational)
}

///|
fn EntryEdit::due(self : EntryEdit) -> @pattern.Rational {
  match self {
    Replace(_, due, _) => due
  }
}

///|
priv enum DeferredEdit {
  Replace(EntrySpec)
  Remove
}

///|
fn deferred_edit(spec : EntrySpec?) -> DeferredEdit {
  match spec {
    Some(spec) => Replace(spec)
    None => Remove
  }
}

///|
/// Exclusive runtime states. Entering has no current material: it is a
/// reservation for a future boundary. Switching and stopping retain the
/// actual current material until their proven boundary.
priv enum EntryState {
  Entering(EntrySpec, @pattern.Rational, @pattern.Rational)
  Current(EntrySpec, @pattern.Rational)
  Switching(EntrySpec, @pattern.Rational, EntryEdit)
  Stopping(EntrySpec, @pattern.Rational, @pattern.Rational)
  Retained(EntrySpec, @pattern.Rational, DeferredEdit)
  Finishing(EntrySpec, @pattern.Rational, @pattern.Rational, EntrySpec)
  Skipped(EntrySpec)
}

///|
fn EntryState::material(self : EntryState) -> EntrySpec {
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
/// One spec per canonical entry of a pattern, in `Pat::entries` order.
fn[S] pattern_entry_specs(
  pattern : @pattern.LoopingPattern[S, @score.ScoreEvent],
) -> Array[EntrySpec] {
  let playback = pattern.playback()
  let result : Array[EntrySpec] = []
  for index, entry in pattern.entries() {
    let (body, period) = entry
    result.push(
      EntrySpec(
        id=body.entry_key(),
        body~,
        start=@pattern.Rational::from_int(0),
        clock=Loops(period),
        source=pattern_content(playback, index),
      ),
    )
  }
  result
}

///|
/// One spec per canonical song entry, in the song's entry order. Each
/// section content becomes a playback pattern once, not per query.
fn[C : @song.SongContent] song_entry_specs(
  song : @song.Song[C],
) -> Array[EntrySpec] {
  song
  .entries()
  .map(entry => {
    // Layer identity, not stack position, keys an entry within its occurrence.
    let occurrence = entry.origin().occurrence().value()
    let layer = entry.origin().layer().value()
    EntrySpec(
      id="\{occurrence.length()}:\{occurrence}/\{layer.length()}:\{layer}/" +
        entry.body().entry_key(),
      body=entry.body(),
      start=entry.start(),
      clock=match entry.body().entry_period() {
        Some(period) => RepeatsUntil(period, entry.end_())
        None => Once(entry.end_())
      },
      source=song_content(entry, entry.content().playback()),
    )
  })
}

///|
fn EntrySpec::next_boundary(
  self : EntrySpec,
  origin : @pattern.Rational,
  period : @pattern.Period,
  now : @pattern.Rational,
) -> @pattern.Rational {
  guard now > self.start else { return self.start }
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
fn next_entry(
  material : EntrySpec,
  origin : @pattern.Rational,
  now : @pattern.Rational,
) -> @pattern.Rational? {
  match material.clock {
    Loops(period) => Some(material.next_boundary(origin, period, now))
    RepeatsUntil(period, end_) => {
      let due = material.next_boundary(origin, period, now)
      if due < end_ {
        Some(due)
      } else {
        None
      }
    }
    Once(_) if now > material.start => None
    Once(_) => Some(material.start)
  }
}

///|
fn same_entry(left : EntrySpec, right : EntrySpec) -> Bool {
  left.start == right.start &&
  left.clock == right.clock &&
  left.body.same_content(right.body)
}

///|
fn idle_entry(material : EntrySpec, spec : EntrySpec) -> Bool {
  guard material.start == spec.start && material.clock == spec.clock else {
    return false
  }
  match spec.clock {
    Loops(period) | RepeatsUntil(period, _) =>
      @pattern.Pat::silence().slow(period.scale()).same_content(spec.body)
    Once(_) => false
  }
}

///|
fn EntryState::retain_if_same(
  self : EntryState,
  spec : EntrySpec,
  grid : @transport.TickGrid,
) -> EntryState? {
  match self {
    Current(material, origin)
    | Switching(material, origin, _)
    | Stopping(material, origin, _)
    | Retained(material, origin, _) =>
      if same_entry(material, spec) {
        Some(Current(spec.entered(material.delay), origin))
      } else {
        None
      }
    Entering(material, origin, due) =>
      if idle_entry(material, spec) {
        None
      } else if material.same_span(spec) {
        let (spec, origin) = entering(material, origin, spec, due, grid)
        Some(Entering(spec, origin, due))
      } else {
        None
      }
    Finishing(current, origin, due, skipped) =>
      if same_entry(skipped, spec) {
        Some(Finishing(current, origin, due, spec))
      } else if same_entry(current, spec) {
        Some(Current(spec.entered(current.delay), origin))
      } else {
        None
      }
    Skipped(material) =>
      if same_entry(material, spec) {
        Some(Skipped(spec))
      } else {
        None
      }
  }
}

///|
/// Preserve a proven exit only when it cannot enter a moved finite occurrence
/// after that occurrence's authored start.
fn plan_change(
  current : EntrySpec,
  origin : @pattern.Rational,
  due : @pattern.Rational,
  replacement : EntrySpec?,
  grid : @transport.TickGrid,
) -> EntryState {
  match replacement {
    None => Stopping(current, origin, due)
    Some(spec) =>
      if !(spec.clock is Loops(_)) &&
        spec.start != current.start &&
        spec.start < due {
        Finishing(current, origin, due, spec)
      } else {
        let (spec, next_origin) = entering(current, origin, spec, due, grid)
        Switching(current, origin, Replace(spec, due, next_origin))
      }
  }
}

///|
/// Parse a prepared entry and the current transport position into exactly one
/// eligible runtime state. A finite occurrence already in progress cannot be
/// represented as Entering and therefore cannot later join midway.
fn entry_for_update(spec : EntrySpec, now : @pattern.Rational) -> EntryState {
  match spec.clock {
    Loops(period) => {
      let due = spec.next_boundary(spec.start, period, now)
      Entering(spec.entered(due - spec.start), spec.start, due)
    }
    _ if spec.clock.ended_by(now) || now > spec.start => Skipped(spec)
    _ => Entering(spec, spec.start, spec.start)
  }
}

///|
fn PlaybackSnapshot::start_entries(
  self : PlaybackSnapshot,
) -> Array[EntryState] {
  self.specs.map(spec => Current(spec, spec.start))
}

///|
/// Each target keeps at most one current and one boundary-proven replacement.
/// Later edits replace the payload while retaining the proven boundary.
fn PlaybackSnapshot::reconcile_entries(
  self : PlaybackSnapshot,
  current : Array[EntryState],
  now : @pattern.Rational,
  grid : @transport.TickGrid,
) -> Array[EntryState] {
  let next = self.specs
  let remaining : Map[String, EntrySpec] = Map([])
  for spec in next {
    remaining[spec.id] = spec
  }
  let result : Array[EntryState] = []
  for entry in current {
    let material = entry.material()
    let replacement = remaining.get(material.id)
    remaining.remove(material.id)
    if replacement is Some(spec) &&
      entry.retain_if_same(spec, grid) is Some(retained) {
      result.push(retained)
      continue
    }
    match entry {
      Skipped(_) =>
        if replacement is Some(spec) {
          result.push(entry_for_update(spec, now))
        }
      Current(material, origin) | Retained(material, origin, _) =>
        match next_entry(material, origin, now) {
          Some(due) =>
            result.push(plan_change(material, origin, due, replacement, grid))
          None =>
            result.push(Retained(material, origin, deferred_edit(replacement)))
        }
      Entering(material, origin, due) =>
        match replacement {
          Some(spec) if idle_entry(material, spec) => ()
          Some(spec) if !spec.same_span(material) =>
            result.push(entry_for_update(spec, now))
          Some(spec) => {
            let (spec, origin) = entering(material, origin, spec, due, grid)
            result.push(Entering(spec, origin, due))
          }
          None => ()
        }
      Switching(material, origin, edit) =>
        result.push(
          plan_change(material, origin, edit.due(), replacement, grid),
        )
      Stopping(material, origin, due) =>
        result.push(plan_change(material, origin, due, replacement, grid))
      Finishing(material, origin, due, _) =>
        result.push(plan_change(material, origin, due, replacement, grid))
    }
  }
  for spec in next {
    guard remaining.contains(spec.id) else { continue }
    result.push(entry_for_update(spec, now))
  }
  result
}

///|
fn replacement_origin(
  current : EntrySpec,
  origin : @pattern.Rational,
  replacement : EntrySpec,
  due : @pattern.Rational,
  grid : @transport.TickGrid,
) -> @pattern.Rational {
  if replacement.start != current.start {
    replacement.start
  } else if replacement.body.entry_period() != current.body.entry_period() {
    match grid.at_or_after(due) {
      Some(tick) => tick
      // No clock reaches `due`, so the replacement never enters.
      None => due
    }
  } else {
    origin
  }
}

///|
fn settle_edit(
  edit : EntryEdit,
  now : @pattern.Rational,
  otherwise : EntryState,
) -> EntryState? {
  guard edit.due() <= now else { return Some(otherwise) }
  match edit {
    Replace(spec, _, origin) =>
      if spec.clock.ended_by(now) {
        None
      } else {
        Some(Current(spec, origin))
      }
  }
}

///|
fn settle_entries(entries : Array[EntryState], now : @pattern.Rational) -> Unit {
  let mut kept = 0
  for index in 0..<entries.length() {
    if settle_entry(entries[index], now) is Some(settled) {
      entries[kept] = settled
      kept += 1
    }
  }
  entries.truncate(kept)
}

///|
fn settle_entry(entry : EntryState, now : @pattern.Rational) -> EntryState? {
  match entry {
    Skipped(_) => Some(entry)
    Current(material, _) if material.clock.ended_by(now) => None
    Current(_, _) => Some(entry)
    Retained(material, _, edit) =>
      if material.clock.ended_by(now) {
        match edit {
          Replace(spec) => Some(Skipped(spec))
          Remove => None
        }
      } else {
        Some(entry)
      }
    Entering(material, origin, due) =>
      if material.clock.ended_by(now) {
        Some(Skipped(material))
      } else if due <= now {
        Some(Current(material, origin))
      } else {
        Some(entry)
      }
    Switching(_, _, edit) => settle_edit(edit, now, entry)
    Stopping(material, _, due) =>
      if due <= now || material.clock.ended_by(now) {
        None
      } else {
        Some(entry)
      }
    Finishing(_, _, due, skipped) =>
      if due <= now {
        Some(Skipped(skipped))
      } else {
        Some(entry)
      }
  }
}

///|
fn EntryState::has_pending(self : EntryState) -> Bool {
  match self {
    Entering(_, _, _)
    | Switching(_, _, _)
    | Stopping(_, _, _)
    | Finishing(_, _, _, _) => true
    Current(_, _) | Retained(_, _, _) | Skipped(_) => false
  }
}

///|
fn EntryState::is_skipped(self : EntryState) -> Bool {
  self is Skipped(_) ||
  self is Finishing(_, _, _, _) ||
  self is Retained(_, _, Replace(_))
}

///|
fn EntrySpec::query_sourced(
  self : EntrySpec,
  origin : @pattern.Rational,
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] {
  (self.source.query_sourced)(self, origin, arc)
}

///|
fn append_entry_segment(
  result : Array[PlaybackSourcedEvent],
  spec : EntrySpec,
  origin : @pattern.Rational,
  arc : @pattern.TimeSpan,
) -> Unit {
  let begin = if arc.begin < spec.start { spec.start } else { arc.begin }
  let end_ = match spec.clock.end_() {
    Some(end_) if end_ < arc.end_ => end_
    _ => arc.end_
  }
  guard begin < end_ else { return }
  let local_arc = @pattern.TimeSpan(begin - origin, end_ - origin)
  result.append(spec.query_sourced(origin, local_arc))
}

///|
fn append_replacement_segment(
  result : Array[PlaybackSourcedEvent],
  edit : EntryEdit,
  arc : @pattern.TimeSpan,
) -> Unit {
  let due = edit.due()
  guard due < arc.end_ else { return }
  if edit is Replace(spec, _, origin) {
    append_entry_segment(
      result,
      spec,
      origin,
      @pattern.TimeSpan(if due > arc.begin { due } else { arc.begin }, arc.end_),
    )
  }
}

///|
/// Split proven transition boundaries without allocating segment arrays. Skipped occurrences have no query behavior.
fn query_sourced_entries(
  entries : Array[EntryState],
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] {
  let result : Array[PlaybackSourcedEvent] = []
  for entry in entries {
    match entry {
      Current(material, origin) | Retained(material, origin, _) =>
        append_entry_segment(result, material, origin, arc)
      Entering(material, origin, due) =>
        if due < arc.end_ {
          append_entry_segment(
            result,
            material,
            origin,
            @pattern.TimeSpan(
              if due > arc.begin {
                due
              } else {
                arc.begin
              },
              arc.end_,
            ),
          )
        }
      Switching(material, origin, edit) => {
        let due = edit.due()
        if due < arc.end_ {
          if due > arc.begin {
            append_entry_segment(
              result,
              material,
              origin,
              @pattern.TimeSpan(arc.begin, due),
            )
          }
          append_replacement_segment(result, edit, arc)
        } else {
          append_entry_segment(result, material, origin, arc)
        }
      }
      Stopping(material, origin, due) =>
        if due > arc.begin {
          append_entry_segment(
            result,
            material,
            origin,
            @pattern.TimeSpan(
              arc.begin,
              if due < arc.end_ {
                due
              } else {
                arc.end_
              },
            ),
          )
        }
      Finishing(material, origin, due, _) =>
        if due > arc.begin {
          append_entry_segment(
            result,
            material,
            origin,
            @pattern.TimeSpan(
              arc.begin,
              if due < arc.end_ {
                due
              } else {
                arc.end_
              },
            ),
          )
        }
      Skipped(_) => ()
    }
  }
  result
}
