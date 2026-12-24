///|
/// One canonical member of a lowered document. Its query, address and
/// control buses come from the same snapshot. Scratch is local to this
/// handle and nested queries reserve independent ranges.
pub struct PlaybackEntry[A, O] {
  priv entry : CompiledEntry[A, O]
  priv buses : Array[ControlBus]
  priv scratch : Array[Event[ScopedValue[A, O]]]
}

///|
fn[A, O] PatternSnapshot::playback_entry(
  self : PatternSnapshot[A, O],
  entry : CompiledEntry[A, O],
) -> PlaybackEntry[A, O] {
  { entry, buses: self.compiled.buses, scratch: [], }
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
/// Long-running playback requires each independent entry to repeat within
/// the supported period. Reading a time interval has no such requirement.
pub fn[A, O] PatternSnapshot::can_loop(self : PatternSnapshot[A, O]) -> Bool {
  self.compiled.entries.all(entry => entry.source.has_bounded_period())
}

///|
fn[A] query_contains_onset(
  event : Event[A],
  arc : @time.Span,
  window : @time.Span,
) -> Bool {
  guard event.whole is Some(whole) && window.contains(whole.start) else {
    return false
  }
  // A wider window can retain a start clipped at the query's left
  // edge, but a fragment beginning later in the query is a continuation.
  event.part.start == whole.start ||
  (event.part.start == arc.start && whole.start < arc.start)
}

///|
/// Query in local time. `at` places the returned events and controls together.
pub fn[A : WithControls, O] PlaybackEntry::query(
  self : PlaybackEntry[A, O],
  arc : @time.Span,
  at~ : Placement = identity_placement,
  onsets? : @time.Span,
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
  arc : @time.Span,
  at~ : Placement = identity_placement,
  onsets? : @time.Span,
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
