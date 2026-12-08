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
  Untracked(UntrackedPatternSnapshot[A])
  Tracked(TrackedPatternSnapshot[A])
}

///|
pub fn[A] UntrackedPatternSnapshot::playback(
  self : UntrackedPatternSnapshot[A],
) -> PlaybackPattern[A] {
  { material: Untracked(self), }
}

///|
pub fn[A] TrackedPatternSnapshot::playback(
  self : TrackedPatternSnapshot[A],
) -> PlaybackPattern[A] {
  { material: Tracked(self), }
}

///|
/// The canonical entries playback keys its materials by, in
/// `Pat::entries` order.
pub fn[A] PlaybackPattern::entries(self : PlaybackPattern[A]) -> Array[Pat[A]] {
  match self.material {
    Untracked(snapshot) => snapshot.pat().entries()
    Tracked(snapshot) => snapshot.pat().entries()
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
    Untracked(snapshot) => { material: Untracked(snapshot.entered(delay)), }
    Tracked(snapshot) => { material: Tracked(snapshot.entered(delay)), }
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
  let result : Array[B] = []
  match self.material {
    Untracked(snapshot) =>
      for event in snapshot.query_sourced_events_for_entry(index, arc) {
        guard on_playback_clock(event.event, within, at) is Some(placed_event) &&
          controls_on_playback_clock(event.controls, within, at)
          is Some(placed_controls) else {
          continue
        }
        result.push(each(placed_event, event.path, placed_controls, None))
      }
    Tracked(snapshot) =>
      for event in snapshot.query_for_entry(index, arc) {
        guard on_playback_clock(event.event, within, at) is Some(placed_event) &&
          controls_on_playback_clock(event.controls, within, at)
          is Some(placed_controls) else {
          continue
        }
        result.push(
          each(placed_event, event.scope, placed_controls, Some(event)),
        )
      }
  }
  result
}

///|
fn[A] on_playback_clock(
  event : Event[A],
  within : Placement?,
  at : Placement,
) -> Event[A]? {
  match within {
    Some(within) =>
      event.checked_placed(within).bind(placed => placed.checked_placed(at))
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
