///|
/// A playback event paired with the material version that produced it.
/// Tracked events retain their source identity and source-frame position.
/// The event and controls share one placement on the playback clock.
pub struct PlaybackSourcedEvent {
  priv item : PlaybackItem
  priv origin : @model.VoiceOrigin
  priv material_start : @time.Rational
}

///|
priv enum PlaybackItem {
  Untracked(@pattern.SnapshotEvent[@score.ScoreEvent, Unit])
  Tracked(@pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin])
}

///|
/// Start of this repetition on the playback clock. A song's signal graph
/// uses song time even when the section has its own origin and rate.
pub fn PlaybackSourcedEvent::material_start(
  self : PlaybackSourcedEvent,
) -> @time.Rational {
  self.material_start
}

///|
/// This event's controls, on the playback clock.
pub fn PlaybackSourcedEvent::controls(
  self : PlaybackSourcedEvent,
) -> @pattern.Controls {
  match self.item {
    Untracked(item) => item.controls()
    Tracked(item) => item.controls()
  }
}

///|
/// The tracked source of this event, as described on the type. `None` for
/// untracked material.
pub fn PlaybackSourcedEvent::source(
  self : PlaybackSourcedEvent,
) -> @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin]? {
  match self.item {
    Untracked(_) => None
    Tracked(item) => Some(item)
  }
}

///|
pub fn PlaybackSourcedEvent::event(
  self : PlaybackSourcedEvent,
) -> @pattern.Event[@score.ScoreEvent] {
  match self.item {
    Untracked(item) => item.event()
    Tracked(item) => item.event()
  }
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
/// Material can carry exact event origins.
pub struct PlaybackSnapshot {
  priv arrangement : Arrangement
}

///|
priv enum Arrangement {
  Pattern(Array[Layer])
  Song(SongMaterial)
}

///|
priv struct SongMaterial {
  bpm : Double?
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
pub fn[O] PlaybackSnapshot::pattern(
  pattern : @pattern.PatternSnapshot[@score.ScoreEvent, O],
) -> PlaybackSnapshot {
  { arrangement: Pattern(pattern_layers(pattern)), }
}

///|
/// A song that plays through the end of the arrangement, including silent
/// gaps, or repeats without resetting the transport when `repeat` is true.
pub fn[C, O] PlaybackSnapshot::song(
  song : @song.Song[C],
  from~ : (C) -> @pattern.PatternSnapshot[@score.ScoreEvent, O],
  repeat~ : Bool = false,
) -> PlaybackSnapshot {
  {
    arrangement: Song({
      bpm: song.bpm(),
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
      entries: occurrence_entries(song.entries_from(from)),
    }),
  }
}

///|
/// Check the period bound only when the caller asks for continuous playback.
pub fn PlaybackSnapshot::can_loop_layers(self : PlaybackSnapshot) -> Bool {
  match self.arrangement {
    Pattern(layers) => layers.all(layer => layer.body.has_bounded_period())
    Song(_) => true
  }
}

///|
/// Whether this is a song rather than a pattern.
pub fn PlaybackSnapshot::is_song(self : PlaybackSnapshot) -> Bool {
  self.arrangement is Song(_)
}

///|
pub fn PlaybackSnapshot::bpm(self : PlaybackSnapshot) -> Double? {
  match self.arrangement {
    Pattern(_) => None
    Song(song) => song.bpm
  }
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
/// The arrangement sets the length of a pass, independently of its ending.
pub fn PlaybackSnapshot::song_duration(
  self : PlaybackSnapshot,
) -> @time.Rational? {
  match self.arrangement {
    Pattern(_) => None
    Song({ ending: Repeats(length) | Ends(length), .. }) => Some(length)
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
    Pattern(_) => None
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
    (Pattern(_), Pattern(_)) => true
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
    Pattern(entries) => entries.length()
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
  priv finished : Bool
}

///|
fn PlaybackSnapshot::done_at(
  self : PlaybackSnapshot,
  num : Int64,
  den : Int64,
) -> Bool {
  match self.arrangement {
    Pattern(entries) => entries.is_empty()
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
  guard snapshot.arrangement is Pattern(next) else {
    return snapshot.started(now)
  }
  let old : Map[String, Layer] = Map([])
  if self.score.arrangement is Pattern(previous) {
    for entry in previous {
      old[entry.key] = entry
    }
  }
  let entries = next.map(entry => {
    let delay = match old.get(entry.key) {
      Some(prior) if prior.body.same_content(entry.body) => prior.delay
      _ => now
    }
    entry.entered(delay)
  })
  PlaybackSnapshot::{ arrangement: Pattern(entries), }.started(now)
}

///|
pub fn PlaybackRun::ended(self : PlaybackRun) -> Bool {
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
/// A block consumes the edit it previewed. An edit queued by an observer
/// during rendering still belongs to the following block.
pub struct NextBlock {
  run : PlaybackRun?
  priv queued : PlaybackSnapshot?
}

///|
/// Decide what plays from this point, without consuming a queued edit.
pub fn PlaybackState::preview(
  self : PlaybackState,
  now : @time.Rational,
) -> NextBlock {
  { run: next_run(self.running, self.pending, now), queued: self.pending, }
}

///|
/// Publish the decision after all fallible control reads have succeeded.
pub fn PlaybackState::commit(self : PlaybackState, block : NextBlock) -> Unit {
  self.running = block.run
  if block.queued is Some(queued) &&
    self.pending is Some(current) &&
    physical_equal(queued, current) {
    self.pending = None
  }
}

///|
/// Accept a snapshot immediately at the next unrendered position.
pub fn PlaybackState::accept(
  self : PlaybackState,
  snapshot : PlaybackSnapshot,
  now : @time.Rational,
) -> Unit {
  self.running = next_run(self.running, Some(snapshot), now)
  self.pending = None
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
) -> Array[PlaybackSourcedEvent] raise @pattern.QueryError {
  let result : Array[PlaybackSourcedEvent] = []
  self.query_into(arc, result)
  result
}

///|
/// Append only onsets when rendering. Never expose a prefix on failure.
pub fn PlaybackRun::query_into(
  self : PlaybackRun,
  arc : @pattern.TimeSpan,
  onsets_only~ : Bool = false,
  out : Array[PlaybackSourcedEvent],
) -> Unit raise @pattern.QueryError {
  let before = out.length()
  errdefer out.truncate(before)
  match self.score.arrangement {
    Pattern(entries) => {
      let clipped = if arc.begin < zero {
        @pattern.TimeSpan(zero, arc.end_)
      } else {
        arc
      }
      guard clipped.begin < clipped.end_ else { return }
      for entry in entries {
        entry.pattern.query_into(clipped, onsets_only, out)
      }
    }
    Song({ ending: Ends(_), entries, .. }) =>
      query_occurrences(entries, arc, zero, onsets_only, out)
    Song({ ending: Repeats(duration), entries, .. } as song) => {
      let mut cursor = arc.begin
      while cursor < arc.end_ {
        guard song.checked_cycle_at(cursor) is Some(repetition) &&
          song.offset_at(repetition) is Some(offset) else {
          raise @pattern.TimeOverflow
        }
        let end_ = match offset.checked_add(duration) {
          Some(rep_end) if rep_end < arc.end_ => rep_end
          Some(_) => arc.end_
          None => raise @pattern.TimeOverflow
        }
        guard end_ > cursor else { raise @pattern.TimeOverflow }
        query_occurrences(
          entries,
          @pattern.TimeSpan(cursor, end_),
          offset,
          onsets_only,
          out,
        )
        cursor = end_
      }
    }
  }
}

///|
pub fn PlaybackSnapshot::query_events(
  self : PlaybackSnapshot,
  arc : @pattern.TimeSpan,
) -> Array[@pattern.Event[@score.ScoreEvent]] raise @pattern.QueryError {
  self.started(arc.begin).query(arc).map(event => event.event())
}
