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
/// both songs with the same occurrence spans and repetition.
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
let zero : @time.Rational = @time.Rational::from_int(0)

///|
pub struct PlaybackRun {
  priv score : PlaybackSnapshot
  priv mut finished : Bool
}

///|
fn PlaybackSnapshot::done_at(
  self : PlaybackSnapshot,
  num : Int64,
  den : Int64,
) -> Bool {
  match self.arrangement {
    Loops(entries) => entries.is_empty()
    Song({ ending: Ends(end_), .. }) => end_.compare_fraction(num, den) <= 0
    Song({ ending: Repeats(_), .. }) => false
  }
}

///|
fn PlaybackSnapshot::started(
  self : PlaybackSnapshot,
  now : @time.Rational,
) -> PlaybackRun {
  { score: self, finished: self.done_at(now.num, now.den), }
}

///|
fn PlaybackRun::continued(
  self : PlaybackRun,
  snapshot : PlaybackSnapshot,
  now : @time.Rational,
) -> PlaybackRun {
  guard snapshot.arrangement is Loops(next) else {
    return snapshot.started(now)
  }
  let old : Map[String, LoopEntry] = Map([])
  if self.score.arrangement is Loops(previous) {
    for entry in previous {
      old[entry.key] = entry
    }
  }
  let entries = next.map(entry => {
    let delay = match old.get(entry.key) {
      Some(prior) if prior.period == entry.period &&
        prior.body.same_content(entry.body) => prior.delay
      _ => now
    }
    entry.entered(delay)
  })
  PlaybackSnapshot::{ arrangement: Loops(entries), }.started(now)
}

///|
fn PlaybackRun::ended(self : PlaybackRun) -> Bool {
  self.finished
}

///|
pub struct PlaybackState {
  priv mut running : PlaybackRun?
  priv mut pending : PlaybackSnapshot?
}

///|
pub fn PlaybackState::PlaybackState() -> PlaybackState {
  { running: None, pending: None, }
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
) -> PlaybackRun? {
  match pending {
    Some(snapshot) =>
      Some(
        match running {
          None => snapshot.started(now)
          Some(run) => run.continued(snapshot, now)
        },
      )
    None => running.map(run => run.score.started(now))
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
      if self.running is Some(run) && !run.ended() {
        run.finished = run.score.done_at(num, den)
      }
    Some(_) => {
      let now = @time.Rational(num, den)
      self.running = next_run(self.running, self.pending, now)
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
  match self.running {
    Some(run) if !run.ended() => self.running
    _ => None
  }
}

///|
/// A complete decision for the next unrendered onset.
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
) -> AcceptedRun {
  let run = next_run(self.running, Some(snapshot), now).unwrap()
  { run, }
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
      match self.running {
        Some(run) => run.score.finite_end()
        _ => None
      }
  }
}

///|
/// The latest accepted snapshot: queued, or else running.
pub fn PlaybackState::latest(self : PlaybackState) -> PlaybackSnapshot? {
  match self.pending {
    Some(pending) => Some(pending)
    None => self.running.map(run => run.score)
  }
}

///|
/// Install an already-checked run in the same serialized owner operation.
pub fn PlaybackState::install_acceptance(
  self : PlaybackState,
  proposed : AcceptedRun,
) -> Unit {
  self.running = Some(proposed.run)
  self.pending = None
}

///|
pub fn PlaybackState::reset(self : PlaybackState) -> Unit {
  self.running = None
  self.pending = None
}

///|
/// Whether the current playback run is a finite song that has finished all
/// entries and reached its musical end on `clock` with no queued snapshot.
pub fn PlaybackState::is_finite_song_finished(
  self : PlaybackState,
  clock : @transport.Clock,
) -> Bool {
  guard self.pending is None && self.running is Some(run) && run.ended() else {
    return false
  }
  match run.score.finite_end() {
    Some(end_) => clock.has_reached_position(end_)
    None => false
  }
}

///|
pub fn PlaybackState::has_pending(self : PlaybackState) -> Bool {
  self.pending is Some(_)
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
  match self.score.arrangement {
    Loops(entries) => {
      guard has_overlapping_entry(entries, num, den, end_num, end_den) else {
        return
      }
      let arc = @pattern.TimeSpan(
        @time.Rational(num, den),
        @time.Rational(end_num, end_den),
      )
      query_sourced_entries_into(entries, arc, true, out)
    }
    Song({ ending: Ends(_), entries, .. }) => {
      guard has_overlapping_entry(entries, num, den, end_num, end_den) else {
        return
      }
      let arc = @pattern.TimeSpan(
        @time.Rational(num, den),
        @time.Rational(end_num, end_den),
      )
      query_sourced_entries_into(entries, arc, true, out)
    }
    Song({ ending: Repeats(duration), entries, .. }) => {
      if num >= 0L && duration.compare_fraction(end_num, end_den) >= 0 {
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
  match self.score.arrangement {
    Loops(entries) => query_sourced_entries_into(entries, arc, onsets_only, out)
    Song({ ending: Ends(_), entries, .. }) =>
      query_sourced_entries_into(entries, arc, onsets_only, out)
    Song({ ending: Repeats(duration), entries, .. } as song) => {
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
  self.started(arc.begin).query(arc).map(event => event.event)
}
