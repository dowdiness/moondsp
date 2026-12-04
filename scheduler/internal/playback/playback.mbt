///|
/// A playback event paired with the material version that produced it.
/// `source` is the lowered event with its authored origin, which only tracked
/// material has; it is `None` for untracked material. Read only its origin,
/// source frame, source start and sound from it: those do not depend on where
/// the event is placed. Its `event()` and `controls()` are not placed; use this
/// type's own `event()` and `controls()` for times and controls.
pub struct PlaybackSourcedEvent {
  priv event : @pattern.Event[@score.ScoreEvent]
  priv origin : @model.VoiceOrigin
  priv source : @pattern.EventWithOrigin[@score.ScoreEvent]?
  priv controls : @pattern.Controls
}

///|
/// This event's controls, on the playback clock.
pub fn PlaybackSourcedEvent::controls(
  self : PlaybackSourcedEvent,
) -> @pattern.Controls {
  self.controls
}

///|
/// The tracked source of this event, as described on the type. `None` for
/// untracked material.
pub fn PlaybackSourcedEvent::source(
  self : PlaybackSourcedEvent,
) -> @pattern.EventWithOrigin[@score.ScoreEvent]? {
  self.source
}

///|
pub fn PlaybackSourcedEvent::event(
  self : PlaybackSourcedEvent,
) -> @pattern.Event[@score.ScoreEvent] {
  self.event
}

///|
pub fn PlaybackSourcedEvent::origin(
  self : PlaybackSourcedEvent,
) -> @model.VoiceOrigin {
  self.origin
}

///|
/// Playback material built once from a pattern or a lowered song: its
/// arrangement, its repetition period, and one entry per canonical material.
/// Whether events carry event origins is the material's own business
/// (`@pattern.PlaybackPattern`); nothing here branches on it.
pub struct PlaybackSnapshot {
  /// A song's occurrences; a pattern has none.
  priv arrangement : Array[OccurrenceSpan]?
  /// How long one repetition of a repeating song lasts; always positive.
  priv period : @pattern.Rational?
  /// Where a song that does not repeat ends.
  priv finite_end : @pattern.Rational?
  priv specs : Array[EntrySpec]
}

///|
/// Where one occurrence of a song plays.
priv struct OccurrenceSpan {
  id : @identity.OccurrenceId
  start : @pattern.Rational
  end_ : @pattern.Rational
}

///|
/// A pattern that plays forever.
pub fn[S] PlaybackSnapshot::pattern(
  pattern : @pattern.LoopingPattern[S, @score.ScoreEvent],
) -> PlaybackSnapshot {
  {
    arrangement: None,
    period: None,
    finite_end: None,
    specs: pattern_entry_specs(pattern),
  }
}

///|
/// A song that ends after its last occurrence, or repeats without resetting
/// the transport when `repeat` is true.
pub fn[C : @song.SongContent] PlaybackSnapshot::song(
  song : @song.Song[C],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  {
    arrangement: Some(
      song
      .occurrences()
      .map(occurrence => {
        id: occurrence.id(),
        start: occurrence.start(),
        end_: occurrence.end_(),
      }),
    ),
    period: if repeat {
      Some(song.duration())
    } else {
      None
    },
    finite_end: if repeat {
      None
    } else {
      Some(song.duration())
    },
    specs: song_entry_specs(song),
  }
}

///|
/// Whether this is a song rather than a pattern.
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.arrangement is Some(_)
}

///|
/// How long one repetition lasts, for a song that repeats.
pub fn PlaybackSnapshot::period(self : PlaybackSnapshot) -> @pattern.Rational? {
  self.period
}

///|
/// Where a song that does not repeat ends.
pub fn PlaybackSnapshot::finite_end(
  self : PlaybackSnapshot,
) -> @pattern.Rational? {
  self.finite_end
}

///|
/// Whether `next` can replace `self` while playing: both are patterns, or
/// both are songs that repeat alike and place the same occurrences at the
/// same spans. A finite occurrence never joins midway, so a song arranged
/// differently would leave started occurrences silent until a new Play.
fn PlaybackSnapshot::continues_as(
  self : PlaybackSnapshot,
  next : PlaybackSnapshot,
) -> Bool {
  match (self.arrangement, next.arrangement) {
    (None, None) => true
    (Some(current), Some(arrangement)) =>
      self.period == next.period &&
      current.length() == arrangement.length() &&
      current
      .iter()
      .all(span => {
        arrangement
        .iter()
        .any(other => {
          other.id == span.id &&
          other.start == span.start &&
          other.end_ == span.end_
        })
      })
    _ => false
  }
}

///|
/// Count source entries independently of the current play position.
pub fn PlaybackSnapshot::material_count(self : PlaybackSnapshot) -> Int32 {
  self.specs.length()
}

///|
fn PlaybackSnapshot::cycle_at(
  self : PlaybackSnapshot,
  now : @pattern.Rational,
) -> Int64 {
  // A song ends after its beginning, so a repetition lasts.
  match self.period {
    Some(period) => (now / period).floor()
    None => 0L
  }
}

///|
fn PlaybackSnapshot::offset_at(
  self : PlaybackSnapshot,
  cycle : Int64,
) -> @pattern.Rational {
  match self.period {
    Some(period) => period * @pattern.Rational(cycle, 1L)
    None => zero
  }
}

///|
let zero : @pattern.Rational = @pattern.Rational::from_int(0)

///|
/// A running entry set cannot exist without the snapshot that owns its identity.
pub struct PlaybackRun {
  priv snapshot : PlaybackSnapshot
  priv mut entries : Array[EntryState]
  priv mut cycle : Int64
}

///|
fn PlaybackRun::PlaybackRun(
  snapshot : PlaybackSnapshot,
  entries : Array[EntryState],
  cycle : Int64,
) -> PlaybackRun {
  { snapshot, entries, cycle, }
}

///|
fn PlaybackRun::ended(self : PlaybackRun) -> Bool {
  guard self.snapshot.period is None else { return false }
  for entry in self.entries {
    guard entry is Skipped(_) else { return false }
  }
  true
}

///|
priv enum Progress {
  Unstarted
  Sounding(PlaybackRun)
  Ended(PlaybackRun)
}

///|
fn PlaybackRun::progress(self : PlaybackRun) -> Progress {
  if self.ended() {
    Ended(self)
  } else {
    Sounding(self)
  }
}

///|
fn Progress::run(self : Progress) -> PlaybackRun? {
  match self {
    Unstarted => None
    Sounding(run) | Ended(run) => Some(run)
  }
}

///|
fn PlaybackRun::settled_at(
  self : PlaybackRun,
  now : @pattern.Rational,
) -> Array[EntryState] {
  let cycle = self.snapshot.cycle_at(now)
  let entries = if cycle != self.cycle {
    self.snapshot.start_entries()
  } else {
    self.entries.copy()
  }
  settle_entries(entries, now - self.snapshot.offset_at(cycle))
  entries
}

///|
fn PlaybackRun::settle(self : PlaybackRun, now : @pattern.Rational) -> Unit {
  let cycle = self.snapshot.cycle_at(now)
  if cycle != self.cycle {
    self.entries = self.snapshot.start_entries()
    self.cycle = cycle
  }
  settle_entries(self.entries, now - self.snapshot.offset_at(cycle))
}

///|
pub struct PlaybackState {
  priv mut progress : Progress
  priv mut pending : PlaybackSnapshot?
}

///|
pub fn PlaybackState::PlaybackState() -> PlaybackState {
  { progress: Unstarted, pending: None, }
}

///|
pub fn PlaybackState::queue(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
) -> Unit {
  self.pending = Some(snapshot)
}

///|
/// Commit what is queued at musical position `num / den`, and settle what sounds.
pub fn PlaybackState::commit_pending(
  self : PlaybackState,
  num : Int64,
  den : Int64,
) -> Unit {
  match self.pending {
    None =>
      match self.progress {
        Sounding(run) => {
          run.settle(@pattern.Rational(num, den))
          if run.ended() {
            self.progress = Ended(run)
          }
        }
        Unstarted | Ended(_) => ()
      }
    Some(snapshot) => {
      let now = @pattern.Rational(num, den)
      let cycle = snapshot.cycle_at(now)
      let local_now = now - snapshot.offset_at(cycle)
      let entries = match self.progress.run() {
        None => snapshot.start_entries()
        Some(run) => snapshot.reconcile_entries(run.settled_at(now), local_now)
      }
      settle_entries(entries, local_now)
      self.progress = PlaybackRun(snapshot, entries, cycle).progress()
      self.pending = None
    }
  }
}

///|
/// The run that sounds from musical position `num / den` on, after committing
/// what is queued.
pub fn PlaybackState::sounding_at(
  self : PlaybackState,
  num : Int64,
  den : Int64,
) -> PlaybackRun? {
  self.commit_pending(num, den)
  match self.progress {
    Sounding(run) => Some(run)
    Unstarted | Ended(_) => None
  }
}

///|
/// Build a bounded owner update without changing the live state. The snapshot
/// limit also covers entries rebuilt by a future song repetition.
pub fn PlaybackState::prepare_acceptance(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
  now : @pattern.Rational,
  material_limit~ : Int32,
  restart~ : Bool,
) -> PlaybackState? {
  guard snapshot.material_count() <= material_limit else { return None }
  let proposed = PlaybackState()
  proposed.progress = if restart { Unstarted } else { self.progress }
  proposed.pending = Some(snapshot)
  proposed.commit_pending(now.num, now.den)
  guard proposed.progress.run() is Some(run) &&
    run.entries.length() <= material_limit else {
    return None
  }
  Some(proposed)
}

///|
/// Whether `snapshot` can replace the latest accepted snapshot without a
/// restart; see `PlaybackSnapshot::continues_as`. Nothing accepted yet
/// continues as anything.
pub fn PlaybackState::continues_as(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
) -> Bool {
  match self.latest() {
    Some(current) => current.continues_as(snapshot)
    None => true
  }
}

///|
/// The latest accepted snapshot's finite end. Matched directly, not through
/// `latest`, because the render path asks every block.
pub fn PlaybackState::finite_end(self : PlaybackState) -> @pattern.Rational? {
  match self.pending {
    Some(pending) => pending.finite_end
    None =>
      match self.progress {
        Sounding(run) | Ended(run) => run.snapshot.finite_end
        Unstarted => None
      }
  }
}

///|
/// The latest accepted snapshot: queued, or else running.
pub fn PlaybackState::latest(self : PlaybackState) -> PlaybackSnapshot? {
  match self.pending {
    Some(pending) => Some(pending)
    None => self.progress.run().map(run => run.snapshot)
  }
}

///|
/// Install an already-checked state in the same serialized owner operation.
pub fn PlaybackState::install_acceptance(
  self : PlaybackState,
  proposed : PlaybackState,
) -> Unit {
  self.progress = proposed.progress
  self.pending = proposed.pending
}

///|
pub fn PlaybackState::reset(self : PlaybackState) -> Unit {
  self.progress = Unstarted
  self.pending = None
}

///|
pub fn PlaybackState::has_pending(self : PlaybackState) -> Bool {
  guard self.pending is None else { return true }
  match self.progress.run() {
    Some(run) => run.entries.any(entry => entry.has_pending())
    None => false
  }
}

///|
pub fn PlaybackState::skipped_entry_count(self : PlaybackState) -> Int32 {
  match self.progress.run() {
    None => 0
    Some(run) => run.entries.iter().filter(entry => entry.is_skipped()).count()
  }
}

///|
/// Accepted material changes still waiting for a reserved entry boundary.
pub fn PlaybackState::pending_entry_count(self : PlaybackState) -> Int32 {
  match self.progress.run() {
    None => 0
    Some(run) => run.entries.iter().filter(entry => entry.has_pending()).count()
  }
}

///|
/// Split at repetition boundaries, rebuilding the next repetition from the
/// latest accepted snapshot even if the boundary falls inside an audio block.
/// Queries never mutate the owner; a subsequent query of the same span agrees.
pub fn PlaybackRun::query(
  self : PlaybackRun,
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] {
  guard self.snapshot.period is Some(duration) else {
    return query_sourced_entries(self.entries, arc)
  }
  let result : Array[PlaybackSourcedEvent] = []
  let mut cursor = arc.begin
  while cursor < arc.end_ {
    let cycle = self.snapshot.cycle_at(cursor)
    let offset = self.snapshot.offset_at(cycle)
    let end_ = if offset + duration < arc.end_ {
      offset + duration
    } else {
      arc.end_
    }
    let entries = if cycle == self.cycle {
      self.entries
    } else {
      self.snapshot.start_entries()
    }
    let local_arc = @pattern.TimeSpan(cursor - offset, end_ - offset)
    let placement = @pattern.Placement(origin=offset)
    for event in query_sourced_entries(entries, local_arc) {
      result.push({
        event: event.event.placed(placement),
        origin: event.origin,
        source: event.source,
        controls: event.controls.placed(placement),
      })
    }
    cursor = end_
  }
  result
}

///|
pub fn PlaybackSnapshot::query_events(
  self : PlaybackSnapshot,
  arc : @pattern.TimeSpan,
) -> Array[@pattern.Event[@score.ScoreEvent]] {
  PlaybackRun(self, self.start_entries(), self.cycle_at(arc.begin))
  .query(arc)
  .map(event => event.event)
}
