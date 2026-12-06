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
/// Playback material built once from a pattern or a lowered song, with one
/// entry per canonical material. Whether events carry event origins is the
/// material's own business (`@pattern.PlaybackPattern`); nothing here
/// branches on it.
pub struct PlaybackSnapshot {
  priv arrangement : Arrangement
}

///|
priv enum Arrangement {
  /// A pattern, which plays forever.
  Loops(Array[LoopEntry])
  Song(SongMaterial)
}

///|
priv struct SongMaterial {
  occurrences : Array[OccurrenceSpan]
  ending : SongEnding
  entries : Array[OccurrenceEntry]
}

///|
priv enum SongEnding {
  /// Repeats without resetting the transport; one repetition lasts this long,
  /// always positive.
  Repeats(@pattern.Rational)
  /// Ends after its last occurrence, here.
  Ends(@pattern.Rational)
}

///|
/// Where one occurrence of a song plays.
priv struct OccurrenceSpan {
  id : @identity.OccurrenceId
  start : @pattern.Rational
  end_ : @pattern.Rational
}

///|
pub fn[S] PlaybackSnapshot::pattern(
  pattern : @pattern.LoopingPattern[S, @score.ScoreEvent],
) -> PlaybackSnapshot {
  { arrangement: Loops(loop_entries(pattern)), }
}

///|
/// A song that ends after its last occurrence, or repeats without resetting
/// the transport when `repeat` is true.
pub fn[C : @song.SongContent] PlaybackSnapshot::song(
  song : @song.Song[C],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  {
    arrangement: Song({
      occurrences: song
      .occurrences()
      .map(occurrence => {
        id: occurrence.id(),
        start: occurrence.start(),
        end_: occurrence.end_(),
      }),
      ending: if repeat {
        Repeats(song.duration())
      } else {
        Ends(song.duration())
      },
      entries: occurrence_entries(song),
    }),
  }
}

///|
/// Whether this is a song rather than a pattern.
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.arrangement is Song(_)
}

///|
/// How long one repetition lasts, for a song that repeats.
pub fn PlaybackSnapshot::period(self : PlaybackSnapshot) -> @pattern.Rational? {
  match self.arrangement {
    Song({ ending: Repeats(period), .. }) => Some(period)
    _ => None
  }
}

///|
/// Where a song that does not repeat ends.
pub fn PlaybackSnapshot::finite_end(
  self : PlaybackSnapshot,
) -> @pattern.Rational? {
  match self.arrangement {
    Song({ ending: Ends(end_), .. }) => Some(end_)
    _ => None
  }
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
    (Loops(_), Loops(_)) => true
    (Song(current), Song(song)) =>
      (match (current.ending, song.ending) {
        (Repeats(period), Repeats(other)) => period == other
        (Ends(_), Ends(_)) => true
        _ => false
      }) &&
      current.occurrences.length() == song.occurrences.length() &&
      current.occurrences.all(span => {
        song.occurrences.any(other => {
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
  match self.arrangement {
    Loops(entries) => entries.length()
    Song(song) => song.entries.length()
  }
}

///|
/// The repetition `now` falls in, and where it began.
fn SongMaterial::repetition_at(
  self : SongMaterial,
  now : @pattern.Rational,
) -> (Int64, @pattern.Rational) {
  match self.ending {
    Repeats(period) => {
      let cycle = (now / period).floor()
      (cycle, period * @pattern.Rational(cycle, 1L))
    }
    Ends(_) => (0L, zero)
  }
}

///|
let zero : @pattern.Rational = @pattern.Rational::from_int(0)

///|
/// What sounds: a pattern's entries, or a song's entries in one repetition.
pub struct PlaybackRun {
  priv mut playing : Playing
}

///|
priv enum Playing {
  Loops(Array[LoopEntry], Array[EntryState[LoopEntry]])
  Song(SongMaterial, Array[EntryState[OccurrenceEntry]], Int64)
}

///|
fn PlaybackSnapshot::started(
  self : PlaybackSnapshot,
  now : @pattern.Rational,
) -> PlaybackRun {
  let playing : Playing = match self.arrangement {
    Loops(specs) => {
      let entries = start_entries(specs)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    Song(song) => {
      let (cycle, offset) = song.repetition_at(now)
      let entries = start_entries(song.entries)
      settle_entries(entries, now - offset)
      Song(song, entries, cycle)
    }
  }
  { playing, }
}

///|
/// This run continued by `snapshot` at `now`, leaving this run unchanged. A
/// snapshot of the other kind starts afresh, entering nothing already begun.
fn PlaybackRun::continued(
  self : PlaybackRun,
  snapshot : PlaybackSnapshot,
  now : @pattern.Rational,
  grid : @transport.TickGrid,
) -> PlaybackRun {
  let playing : Playing = match (self.settled_at(now), snapshot.arrangement) {
    (Loops(_, current), Loops(specs)) => {
      let entries = reconcile_entries(specs, current, now, grid)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    (Song(_, current, _), Song(song)) => {
      let (cycle, offset) = song.repetition_at(now)
      let entries = reconcile_entries(song.entries, current, now - offset, grid)
      settle_entries(entries, now - offset)
      Song(song, entries, cycle)
    }
    (Song(_, _, _), Loops(specs)) => {
      let entries = reconcile_entries(specs, [], now, grid)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    (Loops(_, _), Song(song)) => {
      let (cycle, offset) = song.repetition_at(now)
      let entries = reconcile_entries(song.entries, [], now - offset, grid)
      settle_entries(entries, now - offset)
      Song(song, entries, cycle)
    }
  }
  { playing, }
}

///|
fn PlaybackRun::snapshot(self : PlaybackRun) -> PlaybackSnapshot {
  match self.playing {
    Loops(specs, _) => { arrangement: Loops(specs), }
    Song(song, _, _) => { arrangement: Song(song), }
  }
}

///|
/// A pattern ends only when none of its entries can sound; a repeating song
/// never ends.
fn PlaybackRun::ended(self : PlaybackRun) -> Bool {
  match self.playing {
    Loops(_, entries) => entries.all(entry => entry is Skipped(_))
    Song({ ending: Repeats(_), .. }, _, _) => false
    Song(_, entries, _) => entries.all(entry => entry is Skipped(_))
  }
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
/// The entries settled at `now`, without changing this run.
fn PlaybackRun::settled_at(
  self : PlaybackRun,
  now : @pattern.Rational,
) -> Playing {
  match self.playing {
    Loops(specs, entries) => {
      let entries = entries.copy()
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    Song(song, entries, cycle) => {
      let (next, offset) = song.repetition_at(now)
      let entries = if next != cycle {
        start_entries(song.entries)
      } else {
        entries.copy()
      }
      settle_entries(entries, now - offset)
      Song(song, entries, next)
    }
  }
}

///|
fn PlaybackRun::settle(self : PlaybackRun, now : @pattern.Rational) -> Unit {
  match self.playing {
    Loops(_, entries) => settle_entries(entries, now)
    Song(song, entries, cycle) => {
      let (next, offset) = song.repetition_at(now)
      if next != cycle {
        let entries = start_entries(song.entries)
        settle_entries(entries, now - offset)
        self.playing = Song(song, entries, next)
      } else {
        settle_entries(entries, now - offset)
      }
    }
  }
}

///|
fn PlaybackRun::entry_count(self : PlaybackRun) -> Int32 {
  match self.playing {
    Loops(_, entries) => entries.length()
    Song(_, entries, _) => entries.length()
  }
}

///|
fn PlaybackRun::count(
  self : PlaybackRun,
  loops~ : (EntryState[LoopEntry]) -> Bool,
  occurrences~ : (EntryState[OccurrenceEntry]) -> Bool,
) -> Int32 {
  match self.playing {
    Loops(_, entries) => entries.iter().filter(loops).count()
    Song(_, entries, _) => entries.iter().filter(occurrences).count()
  }
}

///|
pub struct PlaybackState {
  priv mut progress : Progress
  priv mut pending : PlaybackSnapshot?
  priv grid : @transport.TickGrid
}

///|
pub fn PlaybackState::PlaybackState(
  grid~ : @transport.TickGrid,
) -> PlaybackState {
  { progress: Unstarted, pending: None, grid, }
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
  let now = @pattern.Rational(num, den)
  match self.pending {
    None =>
      match self.progress {
        Sounding(run) => {
          run.settle(now)
          if run.ended() {
            self.progress = Ended(run)
          }
        }
        Unstarted | Ended(_) => ()
      }
    Some(snapshot) => {
      let run = match self.progress.run() {
        None => snapshot.started(now)
        Some(run) => run.continued(snapshot, now, self.grid)
      }
      self.progress = run.progress()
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
/// Build a bounded owner update that continues the current progress, without
/// changing the live state.
pub fn PlaybackState::prepare_acceptance(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
  now : @pattern.Rational,
  material_limit~ : Int32,
) -> PlaybackState? {
  let proposed = PlaybackState(grid=self.grid)
  proposed.progress = self.progress
  proposed.pending = Some(snapshot)
  proposed.commit_pending(now.num, now.den)
  guard proposed.progress.run() is Some(run) &&
    run.entry_count() <= material_limit else {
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
    Some(pending) => pending.finite_end()
    None =>
      match self.progress.run() {
        Some({ playing: Song({ ending: Ends(end_), .. }, _, _), }) => Some(end_)
        _ => None
      }
  }
}

///|
/// The latest accepted snapshot: queued, or else running.
pub fn PlaybackState::latest(self : PlaybackState) -> PlaybackSnapshot? {
  match self.pending {
    Some(pending) => Some(pending)
    None => self.progress.run().map(run => run.snapshot())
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
    Some(run) =>
      run.count(loops=entry => entry.has_pending(), occurrences=entry => {
        entry.has_pending()
      }) >
      0
    None => false
  }
}

///|
pub fn PlaybackState::skipped_entry_count(self : PlaybackState) -> Int32 {
  match self.progress.run() {
    None => 0
    Some(run) =>
      run.count(loops=entry => entry.is_skipped(), occurrences=entry => {
        entry.is_skipped()
      })
  }
}

///|
/// Accepted material changes still waiting for a reserved entry boundary.
pub fn PlaybackState::pending_entry_count(self : PlaybackState) -> Int32 {
  match self.progress.run() {
    None => 0
    Some(run) =>
      run.count(loops=entry => entry.has_pending(), occurrences=entry => {
        entry.has_pending()
      })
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
  match self.playing {
    Loops(_, entries) => query_sourced_entries(entries, arc)
    Song({ ending: Ends(_), .. }, entries, _) =>
      query_sourced_entries(entries, arc)
    Song({ ending: Repeats(duration), .. } as song, entries, cycle) => {
      let result : Array[PlaybackSourcedEvent] = []
      let mut cursor = arc.begin
      while cursor < arc.end_ {
        let (repetition, offset) = song.repetition_at(cursor)
        let end_ = if offset + duration < arc.end_ {
          offset + duration
        } else {
          arc.end_
        }
        let entries = if repetition == cycle {
          entries
        } else {
          start_entries(song.entries)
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
  }
}

///|
pub fn PlaybackSnapshot::query_events(
  self : PlaybackSnapshot,
  arc : @pattern.TimeSpan,
) -> Array[@pattern.Event[@score.ScoreEvent]] {
  let playing : Playing = match self.arrangement {
    Loops(specs) => Loops(specs, start_entries(specs))
    Song(song) =>
      Song(song, start_entries(song.entries), song.repetition_at(arc.begin).0)
  }
  PlaybackRun::{ playing, }.query(arc).map(event => event.event)
}
