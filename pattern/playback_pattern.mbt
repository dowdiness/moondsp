///|
/// What a player plays of one pattern snapshot, carrying its origin type `O`
/// (`Unit` when untracked, `EventOrigin` when tracked).
pub struct PlaybackPattern[A, O] {
  priv pat : Pat[A]
  priv sourced : Pat[ScopedValue[A, O]]
  priv entry_sourced : Array[CompiledEntry[A, O]]
  priv buses : Array[ControlBus]
  priv scratch : Array[Event[ScopedValue[A, O]]]
}

///|
pub fn[A] UntrackedPatternSnapshot::playback(
  self : UntrackedPatternSnapshot[A],
) -> PlaybackPattern[A, Unit] {
  {
    pat: self.pat,
    sourced: self.sourced,
    entry_sourced: self.entry_sourced,
    buses: self.buses,
    scratch: [],
  }
}

///|
pub fn[A] TrackedPatternSnapshot::playback(
  self : TrackedPatternSnapshot[A],
) -> PlaybackPattern[A, EventOrigin] {
  {
    pat: self.pat,
    sourced: self.sourced,
    entry_sourced: self.entry_sourced,
    buses: self.buses,
    scratch: [],
  }
}

///|
/// The canonical entries playback keys its materials by, in
/// `Pat::entries` order.
pub fn[A, O] PlaybackPattern::entries(
  self : PlaybackPattern[A, O],
) -> Array[Pat[A]] {
  self.pat.entries()
}

///|
pub struct LoopingPattern[A, O] {
  priv playback : PlaybackPattern[A, O]
  priv entries : Array[(Pat[A], Period)]
}

///|
fn[A, O] looping(playback : PlaybackPattern[A, O]) -> LoopingPattern[A, O]? {
  let entries = []
  for entry in playback.entries() {
    guard entry.metadata.period.bind(bounded_period) is Some(period) else {
      return None
    }
    entries.push((entry, period))
  }
  Some({ playback, entries, })
}

///|
pub fn[A] TrackedPatternSnapshot::looping(
  self : TrackedPatternSnapshot[A],
) -> LoopingPattern[A, EventOrigin]? {
  looping(self.playback())
}

///|
pub fn[A] UntrackedPatternSnapshot::looping(
  self : UntrackedPatternSnapshot[A],
) -> LoopingPattern[A, Unit]? {
  looping(self.playback())
}

///|
pub fn[A, O] LoopingPattern::playback(
  self : LoopingPattern[A, O],
) -> PlaybackPattern[A, O] {
  self.playback
}

///|
pub fn[A, O] LoopingPattern::entries(
  self : LoopingPattern[A, O],
) -> Array[(Pat[A], Period)] {
  self.entries.copy()
}

///|
/// This pattern for material that entered `delay` after its origin: its
/// one-shot signals start there (ADR-0025).
pub fn[A : WithControls, O] PlaybackPattern::entered(
  self : PlaybackPattern[A, O],
  delay : @time.Rational,
) -> PlaybackPattern[A, O] {
  guard delayed_buses(self.buses, delay) is Some(buses) else { return self }
  {
    ..self,
    pat: self.sourced
    .project_controls(buses)
    .address_entries(self.entry_sourced.map(entry => entry.key)),
    buses,
    scratch: [],
  }
}

///|
/// Entry `index`'s events over `arc`, on the playback clock: content time
/// placed by `within` (a song section's placement, when there is one), then
/// by `at`, the material's placement on the playback clock. Each event is
/// handed to `each` with its node path, its controls, and its origin `O`.
/// Invalid indexes return an empty result.
pub fn[A : WithControls, O, B] PlaybackPattern::query_for_entry(
  self : PlaybackPattern[A, O],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  each : (Event[A], PatternNodePath, Controls, O) -> B,
) -> Array[B] {
  let out : Array[B] = []
  self.query_for_entry_into(index, arc, at~, within?, each, out)
  out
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
  // A wider onset window can retain a start clipped at the query's left
  // edge, but a fragment beginning later in the query is a continuation.
  event.part.begin == whole.begin ||
  (event.part.begin == arc.begin && whole.begin < arc.begin)
}

///|
/// Append entry `index`'s events over `arc` directly into `out`.
/// With `onsets_only`, keep starts in `onset_arc` (or `arc` when omitted),
/// not sustaining fragments. A wider `onset_arc` can retain a start
/// clipped at the left edge of `arc`.
pub fn[A : WithControls, O, B] PlaybackPattern::query_for_entry_into(
  self : PlaybackPattern[A, O],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  onsets_only~ : Bool = false,
  onset_arc? : TimeSpan,
  each : (Event[A], PatternNodePath, Controls, O) -> B,
  out : Array[B],
) -> Unit {
  let window = match onset_arc {
    Some(window) => window
    None => arc
  }
  if self.entry_sourced.get(index) is Some(entry) {
    let base = self.scratch.length()
    entry.source.query_into(arc, self.scratch)
    let end = self.scratch.length()
    for i in base..<end {
      let raw = self.scratch[i]
      if onsets_only && !query_contains_onset(raw, arc, window) {
        continue
      }
      let value = raw.value
      let controls = Controls::lowered(
        value.value.controls(),
        value.bindings,
        self.buses,
        raw.part.begin,
      )
      let payload = if value.bindings.is_empty() {
        value.value
      } else {
        value.value.with_controls(controls.values())
      }
      let ev : Event[A] = { whole: raw.whole, part: raw.part, value: payload, }
      guard on_playback_clock(ev, within, at) is Some(placed_event) &&
        controls_on_playback_clock(controls, within, at)
        is Some(placed_controls) else {
        continue
      }
      out.push(each(placed_event, value.scope, placed_controls, value.origin))
    }
    self.scratch.truncate(base)
  }
}

///|
/// Entry `index`'s tracked events over `arc`, on the playback clock, handing
/// each event its full `EventWithOrigin[A]` (with no `Option`).
/// Invalid indexes return an empty result.
pub fn[A : WithControls, B] PlaybackPattern::query_tracked_for_entry(
  self : PlaybackPattern[A, EventOrigin],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  each : (Event[A], PatternNodePath, Controls, EventWithOrigin[A]) -> B,
) -> Array[B] {
  let out : Array[B] = []
  self.query_tracked_for_entry_into(index, arc, at~, within?, each, out)
  out
}

///|
/// Append entry `index`'s tracked events over `arc` directly into `out`,
/// handing each event its full `EventWithOrigin[A]` (with no `Option`).
/// With `onsets_only`, keep starts in `onset_arc` (or `arc` when omitted),
/// not sustaining fragments. A wider `onset_arc` can retain a start
/// clipped at the left edge of `arc`.
pub fn[A : WithControls, B] PlaybackPattern::query_tracked_for_entry_into(
  self : PlaybackPattern[A, EventOrigin],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  onsets_only~ : Bool = false,
  onset_arc? : TimeSpan,
  each : (Event[A], PatternNodePath, Controls, EventWithOrigin[A]) -> B,
  out : Array[B],
) -> Unit {
  let window = match onset_arc {
    Some(window) => window
    None => arc
  }
  if self.entry_sourced.get(index) is Some(entry) {
    let base = self.scratch.length()
    entry.source.query_into(arc, self.scratch)
    let end = self.scratch.length()
    for i in base..<end {
      let raw = self.scratch[i]
      if onsets_only && !query_contains_onset(raw, arc, window) {
        continue
      }
      let event = EventWithOrigin(raw, self.buses)
      guard on_playback_clock(event.event, within, at) is Some(placed_event) &&
        controls_on_playback_clock(event.controls, within, at)
        is Some(placed_controls) else {
        continue
      }
      out.push(each(placed_event, event.scope, placed_controls, event))
    }
    self.scratch.truncate(base)
  }
}

///|
fn[A] on_playback_clock(
  event : Event[A],
  within : Placement?,
  at : Placement,
) -> Event[A]? {
  match within {
    Some(within) =>
      match event.checked_placed(within) {
        Some(placed) => placed.checked_placed(at)
        None => None
      }
    None => event.checked_placed(at)
  }
}

///|
fn controls_on_playback_clock(
  controls : Controls,
  within : Placement?,
  at : Placement,
) -> Controls? {
  let placed = match within {
    Some(within) =>
      match controls.checked_placed(within) {
        Some(p) => p
        None => return None
      }
    None => controls
  }
  placed.checked_on_playback_clock(at.origin)
}
