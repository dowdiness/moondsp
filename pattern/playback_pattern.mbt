///|
/// What a player plays of one pattern snapshot, whether or not its events
/// carry event origins. Untracked and tracked snapshots both become one, so
/// playback has one path whose events carry an origin when their material
/// has one.
pub struct PlaybackPattern[A] {
  priv material : PlaybackMaterial[A]
}

///|
priv enum PlaybackMaterial[A] {
  Untracked(UntrackedPatternSnapshot[A], Array[Event[ScopedValue[A, Unit]]])
  Tracked(TrackedPatternSnapshot[A], Array[Event[ScopedValue[A, EventOrigin]]])
}

///|
pub fn[A] UntrackedPatternSnapshot::playback(
  self : UntrackedPatternSnapshot[A],
) -> PlaybackPattern[A] {
  { material: Untracked(self, []), }
}

///|
pub fn[A] TrackedPatternSnapshot::playback(
  self : TrackedPatternSnapshot[A],
) -> PlaybackPattern[A] {
  { material: Tracked(self, []), }
}

///|
/// The canonical entries playback keys its materials by, in
/// `Pat::entries` order.
pub fn[A] PlaybackPattern::entries(self : PlaybackPattern[A]) -> Array[Pat[A]] {
  match self.material {
    Untracked(snapshot, _) => snapshot.pat().entries()
    Tracked(snapshot, _) => snapshot.pat().entries()
  }
}

///|
pub struct LoopingPattern[S, A] {
  priv source : S
  priv playback : PlaybackPattern[A]
  priv entries : Array[(Pat[A], Period)]
}

///|
fn[S, A] looping(
  source : S,
  playback : PlaybackPattern[A],
) -> LoopingPattern[S, A]? {
  let entries = []
  for entry in playback.entries() {
    guard entry.metadata.period.bind(bounded_period) is Some(period) else {
      return None
    }
    entries.push((entry, period))
  }
  Some({ source, playback, entries, })
}

///|
pub fn[A] TrackedPatternSnapshot::looping(
  self : TrackedPatternSnapshot[A],
) -> LoopingPattern[TrackedPatternSnapshot[A], A]? {
  looping(self, self.playback())
}

///|
pub fn[A] UntrackedPatternSnapshot::looping(
  self : UntrackedPatternSnapshot[A],
) -> LoopingPattern[UntrackedPatternSnapshot[A], A]? {
  looping(self, self.playback())
}

///|
pub fn[S, A] LoopingPattern::source(self : LoopingPattern[S, A]) -> S {
  self.source
}

///|
pub fn[S, A] LoopingPattern::playback(
  self : LoopingPattern[S, A],
) -> PlaybackPattern[A] {
  self.playback
}

///|
pub fn[S, A] LoopingPattern::entries(
  self : LoopingPattern[S, A],
) -> Array[(Pat[A], Period)] {
  self.entries.copy()
}

///|
/// This pattern for material that entered `delay` after its origin: its
/// one-shot signals start there (ADR-0025).
pub fn[A : WithControls] PlaybackPattern::entered(
  self : PlaybackPattern[A],
  delay : @time.Rational,
) -> PlaybackPattern[A] {
  match self.material {
    Untracked(snapshot, _) =>
      { material: Untracked(snapshot.entered(delay), []), }
    Tracked(snapshot, _) => { material: Tracked(snapshot.entered(delay), []), }
  }
}

///|
/// Entry `index`'s events over `arc`, on the playback clock: content time
/// placed by `within` (a song section's placement, when there is one), then
/// by `at`, the material's placement on the playback clock. Each event is
/// handed to `each` with its node path, its controls, and its event origin
/// when the material is tracked. Invalid indexes return an empty result.
pub fn[A : WithControls, B] PlaybackPattern::query_for_entry(
  self : PlaybackPattern[A],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  each : (Event[A], PatternNodePath, Controls, EventWithOrigin[A]?) -> B,
) -> Array[B] {
  let out : Array[B] = []
  self.query_for_entry_into(index, arc, at~, within?, each, out)
  out
}

///|
/// Append entry `index`'s events over `arc` directly into `out`.
/// When `onsets_only` is true, events whose `whole` is `None` or whose
/// `whole.begin` lies outside `onset_arc` (or `arc` when omitted) are skipped
/// before constructing controls, tracked origins, or placed events.
pub fn[A : WithControls, B] PlaybackPattern::query_for_entry_into(
  self : PlaybackPattern[A],
  index : Int32,
  arc : TimeSpan,
  at~ : Placement,
  within? : Placement,
  onsets_only~ : Bool = false,
  onset_arc? : TimeSpan,
  each : (Event[A], PatternNodePath, Controls, EventWithOrigin[A]?) -> B,
  out : Array[B],
) -> Unit {
  let window = match onset_arc {
    Some(window) => window
    None => arc
  }
  match self.material {
    Untracked(snapshot, scratch) =>
      if snapshot.entry_sourced.get(index) is Some(entry) {
        let base = scratch.length()
        entry.source.query_into(arc, scratch)
        let end = scratch.length()
        for i in base..<end {
          let raw = scratch[i]
          if onsets_only {
            guard raw.whole is Some(whole) && window.contains(whole.begin) else {
              continue
            }
          }
          let value = raw.value
          let controls = Controls::lowered(
            value.value.controls(),
            value.bindings,
            snapshot.buses,
            raw.part.begin,
          )
          let payload = if value.bindings.is_empty() {
            value.value
          } else {
            value.value.with_controls(controls.values())
          }
          let ev : Event[A] = {
            whole: raw.whole,
            part: raw.part,
            value: payload,
          }
          guard on_playback_clock(ev, within, at) is Some(placed_event) &&
            controls_on_playback_clock(controls, within, at)
            is Some(placed_controls) else {
            continue
          }
          out.push(each(placed_event, value.scope, placed_controls, None))
        }
        scratch.truncate(base)
      }
    Tracked(snapshot, scratch) =>
      if snapshot.entry_sourced.get(index) is Some(entry) {
        let base = scratch.length()
        entry.source.query_into(arc, scratch)
        let end = scratch.length()
        for i in base..<end {
          let raw = scratch[i]
          if onsets_only {
            guard raw.whole is Some(whole) && window.contains(whole.begin) else {
              continue
            }
          }
          let event = EventWithOrigin(raw, snapshot.buses)
          guard on_playback_clock(event.event, within, at) is Some(placed_event) &&
            controls_on_playback_clock(event.controls, within, at)
            is Some(placed_controls) else {
            continue
          }
          out.push(
            each(placed_event, event.scope, placed_controls, Some(event)),
          )
        }
        scratch.truncate(base)
      }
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
