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
  priv arrangement : Arrangement
}

///|
priv enum Arrangement {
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
  Repeats(@time.Rational)
  Ends(@time.Rational)
}

///|
/// Where one occurrence of a song plays.
priv struct OccurrenceSpan {
  id : @identity.OccurrenceId
  start : @time.Rational
  end_ : @time.Rational
}

///|
/// Origin kind a `LoopingPattern` carries into `PlaybackSnapshot::pattern`.
pub trait PlaybackOrigin {
  fn pattern_snapshot(@pattern.LoopingPattern[@score.ScoreEvent, Self]) -> PlaybackSnapshot
}

///|
pub impl PlaybackOrigin for Unit with fn pattern_snapshot(pattern) {
  { arrangement: Loops(loop_entries_untracked(pattern)), }
}

///|
pub impl PlaybackOrigin for @pattern.EventOrigin with fn pattern_snapshot(
  pattern,
) {
  { arrangement: Loops(loop_entries_tracked(pattern)), }
}

///|
/// Section content a `Song` carries into `PlaybackSnapshot::song`.
pub trait PlaybackSongContent: @song.SongContent {
  fn song_snapshot(@song.Song[Self], repeat~ : Bool) -> PlaybackSnapshot
}

///|
fn[C] build_song_snapshot(
  song : @song.Song[C],
  entries : Array[OccurrenceEntry],
  repeat : Bool,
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
      entries,
    }),
  }
}

///|
pub impl PlaybackSongContent for @pattern.UntrackedPatternSnapshot[
  @score.ScoreEvent,
] with fn song_snapshot(song, repeat~) {
  build_song_snapshot(song, occurrence_entries_untracked(song), repeat)
}

///|
pub impl PlaybackSongContent for @pattern.TrackedPatternSnapshot[
  @score.ScoreEvent,
] with fn song_snapshot(song, repeat~) {
  build_song_snapshot(song, occurrence_entries_tracked(song), repeat)
}

///|
pub fn[O : PlaybackOrigin] PlaybackSnapshot::pattern(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, O],
) -> PlaybackSnapshot {
  O::pattern_snapshot(pattern)
}

///|
/// A song that ends after its last occurrence, or repeats without resetting
/// the transport when `repeat` is true.
pub fn[C : PlaybackSongContent] PlaybackSnapshot::song(
  song : @song.Song[C],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  C::song_snapshot(song, repeat~)
}

///|
/// Whether this is a song rather than a pattern.
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.arrangement is Song(_)
}

///|
/// How long one repetition lasts, for a song that repeats.
pub fn PlaybackSnapshot::period(self : PlaybackSnapshot) -> @time.Rational? {
  match self.arrangement {
    Song({ ending: Repeats(period), .. }) => Some(period)
    _ => None
  }
}

///|
/// Where a song that does not repeat ends.
pub fn PlaybackSnapshot::finite_end(self : PlaybackSnapshot) -> @time.Rational? {
  match self.arrangement {
    Song({ ending: Ends(end_), .. }) => Some(end_)
    _ => None
  }
}

///|
/// Earliest song placement; a looping pattern starts at the origin.
pub fn PlaybackSnapshot::first_part_start(
  self : PlaybackSnapshot,
) -> @time.Rational? {
  match self.arrangement {
    Loops(_) => None
    Song(song) =>
      song.occurrences
      .iter()
      .fold(init=None, (first, part) => {
        match first {
          Some(start) if start <= part.start => first
          _ => Some(part.start)
        }
      })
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
fn SongMaterial::checked_cycle_at(
  self : SongMaterial,
  now : @time.Rational,
) -> Int64? {
  match self.ending {
    Repeats(period) =>
      match now.checked_div(period) {
        Some(q) => Some(q.floor())
        None => None
      }
    Ends(_) => Some(0L)
  }
}

///|
fn SongMaterial::cycle_at(self : SongMaterial, now : @time.Rational) -> Int64 {
  self.checked_cycle_at(now).unwrap_or(0L)
}

///|
fn SongMaterial::offset_at(
  self : SongMaterial,
  cycle : Int64,
) -> @time.Rational? {
  match self.ending {
    Repeats(period) => period.checked_mul(@time.Rational(cycle, 1L))
    Ends(_) => Some(zero)
  }
}

///|
fn SongMaterial::local_time(
  self : SongMaterial,
  now : @time.Rational,
  cycle : Int64,
) -> @time.Rational {
  match self.offset_at(cycle) {
    Some(offset) =>
      match now.checked_sub(offset) {
        Some(local_now) => local_now
        None => zero
      }
    None => zero
  }
}

///|
let zero : @time.Rational = @time.Rational::from_int(0)

///|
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
  now : @time.Rational,
) -> PlaybackRun {
  let playing : Playing = match self.arrangement {
    Loops(specs) => {
      let entries = start_entries(specs)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    Song(song) => {
      let cycle = song.cycle_at(now)
      let local_now = song.local_time(now, cycle)
      let entries = start_entries(song.entries)
      settle_entries(entries, local_now)
      Song(song, entries, cycle)
    }
  }
  { playing, }
}

///|
fn PlaybackRun::continued(
  self : PlaybackRun,
  snapshot : PlaybackSnapshot,
  now : @time.Rational,
  grid : @transport.TickGrid,
) -> PlaybackRun {
  let playing : Playing = match (self.settled_at(now), snapshot.arrangement) {
    (Loops(_, current), Loops(specs)) => {
      let entries = reconcile_entries(specs, current, now, grid)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    (Song(_, current, _), Song(song)) => {
      let cycle = song.cycle_at(now)
      let local_now = song.local_time(now, cycle)
      let entries = reconcile_entries(song.entries, current, local_now, grid)
      settle_entries(entries, local_now)
      Song(song, entries, cycle)
    }
    (Song(_, _, _), Loops(specs)) => {
      let entries = reconcile_entries(specs, [], now, grid)
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    (Loops(_, _), Song(song)) => {
      let cycle = song.cycle_at(now)
      let local_now = song.local_time(now, cycle)
      let entries = reconcile_entries(song.entries, [], local_now, grid)
      settle_entries(entries, local_now)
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
fn PlaybackRun::settled_at(self : PlaybackRun, now : @time.Rational) -> Playing {
  match self.playing {
    Loops(specs, entries) => {
      let entries = entries.copy()
      settle_entries(entries, now)
      Loops(specs, entries)
    }
    Song(song, entries, cycle) => {
      let next = song.cycle_at(now)
      let local_now = song.local_time(now, next)
      let entries = if next != cycle {
        start_entries(song.entries)
      } else {
        entries.copy()
      }
      settle_entries(entries, local_now)
      Song(song, entries, next)
    }
  }
}

///|
fn PlaybackRun::settle_fraction(
  self : PlaybackRun,
  num : Int64,
  den : Int64,
) -> Unit {
  match self.playing {
    Loops(_, entries) => settle_entries_fraction(entries, num, den)
    Song({ ending: Ends(_), .. }, entries, _) =>
      settle_entries_fraction(entries, num, den)
    Song({ ending: Repeats(period), .. } as song, entries, cycle) => {
      if cycle == 0L && period.compare_fraction(num, den) > 0 && num >= 0L {
        settle_entries_fraction(entries, num, den)
        return
      }
      let now = @time.Rational(num, den)
      let next = song.cycle_at(now)
      let local_now = song.local_time(now, next)
      if next != cycle {
        let entries = start_entries(song.entries)
        settle_entries(entries, local_now)
        self.playing = Song(song, entries, next)
      } else {
        settle_entries(entries, local_now)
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
/// Compute the next playback run at `now` from the current run and an optional
/// pending snapshot, without mutating `running`.
fn next_run(
  running : PlaybackRun?,
  pending : PlaybackSnapshot?,
  now : @time.Rational,
  grid : @transport.TickGrid,
) -> PlaybackRun? {
  match pending {
    Some(snapshot) =>
      Some(
        match running {
          None => snapshot.started(now)
          Some(run) => run.continued(snapshot, now, grid)
        },
      )
    None => running.map(run => { playing: run.settled_at(now), })
  }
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
          run.settle_fraction(num, den)
          if run.ended() {
            self.progress = Ended(run)
          }
        }
        Unstarted | Ended(_) => ()
      }
    Some(_) => {
      let now = @time.Rational(num, den)
      self.progress = match
        next_run(self.progress.run(), self.pending, now, self.grid) {
        Some(run) => run.progress()
        None => Unstarted
      }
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
/// A playback run verified against the material limit and ready to install.
pub struct AcceptedRun {
  priv run : PlaybackRun
}

///|
/// Build a bounded owner update that continues the current progress, without
/// changing the live state.
pub fn PlaybackState::prepare_acceptance(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
  now : @time.Rational,
  material_limit~ : Int32,
) -> AcceptedRun? {
  guard next_run(self.progress.run(), Some(snapshot), now, self.grid)
    is Some(run) &&
    run.entry_count() <= material_limit else {
    return None
  }
  Some({ run, })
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
pub fn PlaybackState::finite_end(self : PlaybackState) -> @time.Rational? {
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
/// Install an already-checked run in the same serialized owner operation.
pub fn PlaybackState::install_acceptance(
  self : PlaybackState,
  proposed : AcceptedRun,
) -> Unit {
  self.progress = proposed.run.progress()
  self.pending = None
}

///|
pub fn PlaybackState::reset(self : PlaybackState) -> Unit {
  self.progress = Unstarted
  self.pending = None
}

///|
/// Whether the current playback run is a finite song that has finished all
/// entries and reached its musical end on `clock` with no queued snapshot.
pub fn PlaybackState::is_finite_song_finished(
  self : PlaybackState,
  clock : @transport.Clock,
) -> Bool {
  guard self.pending is None && self.progress is Ended(run) else {
    return false
  }
  match run.playing {
    Song({ ending: Ends(end_), .. }, _, _) => clock.has_reached_position(end_)
    _ => false
  }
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
  let result : Array[PlaybackSourcedEvent] = []
  self.query_into(arc, result)
  result
}

///|
/// Append queried events for `arc` directly into `out`.
pub fn PlaybackRun::query_into(
  self : PlaybackRun,
  arc : @pattern.TimeSpan,
  out : Array[PlaybackSourcedEvent],
) -> Unit {
  self.query_into_impl(arc, false, out)
}

///|
/// Append onset events whose `whole.begin` lies in `[num/den, end_num/end_den)`
/// directly into `out`, skipping `TimeSpan` construction when no entry overlaps
/// the block and skipping event/control construction for sustaining fragments.
pub fn PlaybackRun::query_onsets_into(
  self : PlaybackRun,
  num : Int64,
  den : Int64,
  end_num : Int64,
  end_den : Int64,
  out : Array[PlaybackSourcedEvent],
) -> Unit {
  match self.playing {
    Loops(_, entries) => {
      guard has_overlapping_entry(entries, num, den, end_num, end_den) else {
        return
      }
      let arc = @pattern.TimeSpan(
        @time.Rational(num, den),
        @time.Rational(end_num, end_den),
      )
      query_sourced_entries_into(entries, arc, true, out)
    }
    Song({ ending: Ends(_), .. }, entries, _) => {
      guard has_overlapping_entry(entries, num, den, end_num, end_den) else {
        return
      }
      let arc = @pattern.TimeSpan(
        @time.Rational(num, den),
        @time.Rational(end_num, end_den),
      )
      query_sourced_entries_into(entries, arc, true, out)
    }
    Song({ ending: Repeats(duration), .. }, entries, cycle) => {
      if cycle == 0L &&
        num >= 0L &&
        duration.compare_fraction(end_num, end_den) >= 0 {
        guard has_overlapping_entry(entries, num, den, end_num, end_den) else {
          return
        }
        let arc = @pattern.TimeSpan(
          @time.Rational(num, den),
          @time.Rational(end_num, end_den),
        )
        query_sourced_entries_into(entries, arc, true, out)
        return
      }
      let arc = @pattern.TimeSpan(
        @time.Rational(num, den),
        @time.Rational(end_num, end_den),
      )
      self.query_into_impl(arc, true, out)
    }
  }
}

///|
fn PlaybackRun::query_into_impl(
  self : PlaybackRun,
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
  out : Array[PlaybackSourcedEvent],
) -> Unit {
  match self.playing {
    Loops(_, entries) =>
      query_sourced_entries_into(entries, arc, onsets_only, out)
    Song({ ending: Ends(_), .. }, entries, _) =>
      query_sourced_entries_into(entries, arc, onsets_only, out)
    Song({ ending: Repeats(duration), .. } as song, entries, cycle) => {
      let mut cursor = arc.begin
      while cursor < arc.end_ {
        guard song.checked_cycle_at(cursor) is Some(repetition) &&
          song.offset_at(repetition) is Some(offset) else {
          break
        }
        let end_ = match offset.checked_add(duration) {
          Some(rep_end) if rep_end < arc.end_ => rep_end
          _ => arc.end_
        }
        guard end_ > cursor else { break }
        let entries = if repetition == cycle {
          entries
        } else {
          start_entries(song.entries)
        }
        let local_arc = if offset.num == 0L {
          @pattern.TimeSpan(cursor, end_)
        } else {
          guard cursor.checked_sub(offset) is Some(local_begin) &&
            end_.checked_sub(offset) is Some(local_end) else {
            break
          }
          @pattern.TimeSpan(local_begin, local_end)
        }
        let base = out.length()
        query_sourced_entries_into(entries, local_arc, onsets_only, out)
        if offset.num != 0L {
          let placement = @pattern.Placement(origin=offset)
          let mut write = base
          for i in base..<out.length() {
            let event = out[i]
            guard event.event.checked_placed(placement) is Some(placed_event) &&
              event.controls.checked_placed(placement) is Some(placed_controls) else {
              continue
            }
            out[write] = {
              event: placed_event,
              origin: event.origin,
              source: event.source,
              controls: placed_controls,
            }
            write += 1
          }
          out.truncate(write)
        }
        cursor = end_
      }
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
      Song(song, start_entries(song.entries), song.cycle_at(arc.begin))
  }
  PlaybackRun::{ playing, }.query(arc).map(event => event.event)
}
