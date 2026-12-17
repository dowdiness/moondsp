///|
/// One canonical member of a lowered document. Its query, address and
/// control buses come from the same snapshot. Scratch is local to this
/// handle and nested queries reserve independent ranges.
pub struct PlaybackEntry[A, O] {
  priv entry : CompiledEntry[A, O]
  priv for_renderer : (PlaybackEntry[A, O]) -> PlaybackSource[A]
  priv buses : Array[ControlBus]
  priv scratch : Array[Event[ScopedValue[A, O]]]
}

///|
fn[A, O] PatternSnapshot::playback_entry(
  self : PatternSnapshot[A, O],
  entry : CompiledEntry[A, O],
) -> PlaybackEntry[A, O] {
  {
    entry,
    for_renderer: self.for_renderer,
    buses: self.compiled.buses,
    scratch: [],
  }
}

///|
/// An offline renderer can queue entries with and without source tracking.
/// Each case preserves the entry's precise event type.
#internal(offline_rendering)
pub enum PlaybackSource[A] {
  Untracked(PlaybackEntry[A, Unit])
  Tracked(PlaybackEntry[A, EventOrigin])
}

///|
/// Preserve source tracking when combining entries in one renderer.
#internal(offline_rendering, "Use PlaybackEntry::query to inspect events")
pub fn[A, O] PlaybackEntry::for_renderer(
  self : PlaybackEntry[A, O],
) -> PlaybackSource[A] {
  (self.for_renderer)(self)
}

///|
#internal(offline_rendering)
pub fn[A] PlaybackSource::entered(
  self : PlaybackSource[A],
  delay : @time.Rational,
) -> PlaybackSource[A] {
  match self {
    Untracked(entry) => Untracked(entry.entered(delay))
    Tracked(entry) => Tracked(entry.entered(delay))
  }
}

///|
/// Missing entries are distinguished from members that happen to be silent.
pub fn[A, O] PatternSnapshot::entry(
  self : PatternSnapshot[A, O],
  index : Int32,
) -> PlaybackEntry[A, O]? {
  self.compiled.entries.get(index).map(entry => self.playback_entry(entry))
}

///|
/// Members in the same order as `pat().entries()`.
pub fn[A, O] PatternSnapshot::entries(
  self : PatternSnapshot[A, O],
) -> Array[PlaybackEntry[A, O]] {
  self.compiled.entries.map(entry => self.playback_entry(entry))
}

///|
pub fn[A : WithControls, O] PlaybackEntry::pat(
  self : PlaybackEntry[A, O],
) -> Pat[A] {
  self.entry.source
  .project_controls(self.buses)
  .with_scope(Addressed(self.entry.address()))
}

///|
pub struct LoopingPattern[A, O] {
  priv entries : Array[(PlaybackEntry[A, O], Period)]
}

///|
/// A loop requires a bounded period for every independent member.
pub fn[A, O] PatternSnapshot::looping(
  self : PatternSnapshot[A, O],
) -> LoopingPattern[A, O]? {
  let entries = []
  for entry in self.compiled.entries {
    guard entry.source.entry_period().bind(bounded_period) is Some(period) else {
      return None
    }
    entries.push((self.playback_entry(entry), period))
  }
  Some({ entries, })
}

///|
pub fn[A, O] LoopingPattern::entries(
  self : LoopingPattern[A, O],
) -> ArrayView[(PlaybackEntry[A, O], Period)] {
  self.entries[:]
}

///|
/// A delayed entry restarts its one-shot signals at the entry instant.
fn[A, O] PlaybackEntry::entered(
  self : PlaybackEntry[A, O],
  delay : @time.Rational,
) -> PlaybackEntry[A, O] {
  guard delayed_buses(self.buses, delay) is Some(buses) else { return self }
  { ..self, buses, scratch: [], }
}

///|
fn[A] query_contains_onset(
  event : Event[A],
  arc : TimeSpan,
  window : TimeSpan,
) -> Bool {
  guard event.whole is Some(whole) && window.contains(whole.begin) else {
    return false
  }
  // A wider window can retain a start clipped at the query's left
  // edge, but a fragment beginning later in the query is a continuation.
  event.part.begin == whole.begin ||
  (event.part.begin == arc.begin && whole.begin < arc.begin)
}

///|
/// Query in local time. `at` places the returned events and controls together.
pub fn[A : WithControls, O] PlaybackEntry::query(
  self : PlaybackEntry[A, O],
  arc : TimeSpan,
  at~ : Placement = identity_placement,
  onsets? : TimeSpan,
) -> Array[SnapshotEvent[A, O]] raise QueryError {
  let out = []
  self.query_into(arc, at~, onsets?, event => event, out)
  out
}

///|
/// Append projected events. Supplying `onsets` keeps only attacks in that
/// local window. It can be wider than `arc` when clipping to an occurrence.
/// A failed query leaves the caller's prefix intact.
pub fn[A : WithControls, O, B] PlaybackEntry::query_into(
  self : PlaybackEntry[A, O],
  arc : TimeSpan,
  at~ : Placement = identity_placement,
  onsets? : TimeSpan,
  each : (SnapshotEvent[A, O]) -> B,
  out : Array[B],
) -> Unit raise QueryError {
  let before = out.length()
  errdefer out.truncate(before)
  let base = self.scratch.length()
  defer self.scratch.truncate(base)
  self.entry.source.query_into(arc, self.scratch)
  let end = self.scratch.length()
  for i in base..<end {
    let raw = self.scratch[i]
    if onsets is Some(window) && !query_contains_onset(raw, arc, window) {
      continue
    }
    let item = SnapshotEvent(raw, self.buses)
    out.push(each(item.placed(at)))
  }
}
