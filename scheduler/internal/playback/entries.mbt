///|
priv trait Entry {
  fn overlaps_fraction(Self, Int64, Int64, Int64, Int64) -> Bool
  fn clip(Self, @pattern.TimeSpan) -> @pattern.TimeSpan
  fn query_sourced_into(
    Self,
    @pattern.TimeSpan,
    Bool,
    Array[PlaybackSourcedEvent],
  ) -> Unit
}

///|
priv enum PlaybackSource {
  Untracked(@pattern.PlaybackPattern[@score.ScoreEvent, Unit])
  Tracked(@pattern.PlaybackPattern[@score.ScoreEvent, @pattern.EventOrigin])
}

///|
fn PlaybackSource::entered(
  self : PlaybackSource,
  delay : @time.Rational,
) -> PlaybackSource {
  match self {
    Untracked(pattern) => Untracked(pattern.entered(delay))
    Tracked(pattern) => Tracked(pattern.entered(delay))
  }
}

///|
priv struct LoopEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  period : @pattern.Period
  pattern : PlaybackSource
  index : Int32
  delay : @time.Rational
}

///|
/// This material entered `delay` after its origin: its one-shot signals
/// start at its entry (ADR-0025).
fn LoopEntry::entered(self : LoopEntry, delay : @time.Rational) -> LoopEntry {
  guard delay.num != 0L else { return self }
  let pattern = self.pattern.entered(delay)
  { ..self, pattern, delay, }
}

///|
/// Named functions, not lambdas, so a query constructs no closure.
fn untracked_pattern_event(
  event : @pattern.Event[@score.ScoreEvent],
  path : @pattern.PatternNodePath,
  controls : @pattern.Controls,
  _origin : Unit,
) -> PlaybackSourcedEvent {
  { event, origin: @model.VoiceOrigin::Pattern(path), source: None, controls, }
}

///|
fn tracked_pattern_event(
  event : @pattern.Event[@score.ScoreEvent],
  path : @pattern.PatternNodePath,
  controls : @pattern.Controls,
  source : @pattern.EventWithOrigin[@score.ScoreEvent],
) -> PlaybackSourcedEvent {
  {
    event,
    origin: @model.VoiceOrigin::Pattern(path),
    source: Some(source),
    controls,
  }
}

///|
impl Entry for LoopEntry with fn overlaps_fraction(_, _, _, end_num, _) {
  end_num > 0L
}

///|
impl Entry for LoopEntry with fn clip(_, arc) {
  if arc.begin < zero {
    @pattern.TimeSpan(zero, arc.end_)
  } else {
    arc
  }
}

///|
impl Entry for LoopEntry with fn query_sourced_into(self, arc, onsets_only, out) {
  match self.pattern {
    Untracked(pattern) =>
      pattern.query_for_entry_into(
        self.index,
        arc,
        at=@pattern.Placement(origin=zero),
        onsets_only~,
        untracked_pattern_event,
        out,
      )
    Tracked(pattern) =>
      pattern.query_tracked_for_entry_into(
        self.index,
        arc,
        at=@pattern.Placement(origin=zero),
        onsets_only~,
        tracked_pattern_event,
        out,
      )
  }
}

///|
priv enum OccurrenceSource {
  Untracked(
    @pattern.PlaybackPattern[@score.ScoreEvent, Unit],
    (
      @pattern.Event[@score.ScoreEvent],
      @pattern.PatternNodePath,
      @pattern.Controls,
      Unit,
    ) -> PlaybackSourcedEvent,
  )
  Tracked(
    @pattern.PlaybackPattern[@score.ScoreEvent, @pattern.EventOrigin],
    (
      @pattern.Event[@score.ScoreEvent],
      @pattern.PatternNodePath,
      @pattern.Controls,
      @pattern.EventWithOrigin[@score.ScoreEvent],
    ) -> PlaybackSourcedEvent,
  )
}

///|
priv struct OccurrenceEntry {
  start : @time.Rational
  end_ : @time.Rational
  content : OccurrenceSource
  index : Int32
  section : @pattern.Placement
}

///|
impl Entry for OccurrenceEntry with fn overlaps_fraction(
  self,
  num,
  den,
  end_num,
  end_den,
) {
  self.start.compare_fraction(end_num, end_den) < 0 &&
  self.end_.compare_fraction(num, den) > 0
}

///|
impl Entry for OccurrenceEntry with fn clip(self, arc) {
  let end_ = self.end_
  @pattern.TimeSpan(
    if arc.begin < self.start {
      self.start
    } else {
      arc.begin
    },
    if end_ < arc.end_ {
      end_
    } else {
      arc.end_
    },
  )
}

///|
/// Entry segments already clip `arc` to the occurrence.
impl Entry for OccurrenceEntry with fn query_sourced_into(
  self,
  arc,
  onsets_only,
  out,
) {
  guard self.section.checked_local_span(arc) is Some(content_arc) else {
    return
  }
  match self.content {
    Untracked(pattern, each) =>
      pattern.query_for_entry_into(
        self.index,
        content_arc,
        at=@pattern.Placement(origin=zero),
        within=self.section,
        onsets_only~,
        each,
        out,
      )
    Tracked(pattern, each) =>
      pattern.query_tracked_for_entry_into(
        self.index,
        content_arc,
        at=@pattern.Placement(origin=zero),
        within=self.section,
        onsets_only~,
        each,
        out,
      )
  }
}

///|
/// One spec per canonical entry of a pattern, in `Pat::entries` order.
fn loop_entries_with_source(
  entries : Array[(@pattern.Pat[@score.ScoreEvent], @pattern.Period)],
  playback : PlaybackSource,
) -> Array[LoopEntry] {
  entries.mapi((index, entry) => {
    let (body, period) = entry
    {
      key: body.entry_key(),
      body,
      period,
      pattern: playback,
      index,
      delay: zero,
    }
  })
}

///|
fn loop_entries_untracked(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, Unit],
) -> Array[LoopEntry] {
  loop_entries_with_source(pattern.entries(), Untracked(pattern.playback()))
}

///|
fn loop_entries_tracked(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, @pattern.EventOrigin],
) -> Array[LoopEntry] {
  loop_entries_with_source(pattern.entries(), Tracked(pattern.playback()))
}

///|
/// One spec per canonical song entry, in the song's entry order. Each
/// section content becomes a playback pattern once, not per query.
fn[C : @song.SongContent] occurrence_entries_with_source(
  song : @song.Song[C],
  make_source : (C, @model.VoiceOrigin) -> OccurrenceSource,
) -> Array[OccurrenceEntry] {
  song
  .entries()
  .map(entry => {
    let origin = @model.VoiceOrigin::Song(entry.origin())
    {
      start: entry.start(),
      end_: entry.end_(),
      content: make_source(entry.content(), origin),
      index: entry.content_entry(),
      section: entry.placement(),
    }
  })
}

///|
fn occurrence_entries_untracked(
  song : @song.Song[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]],
) -> Array[OccurrenceEntry] {
  occurrence_entries_with_source(song, (content, origin) => {
    Untracked(content.playback(), (event, _, controls, _) => PlaybackSourcedEvent::{
      event,
      origin,
      source: None,
      controls,
    })
  })
}

///|
fn occurrence_entries_tracked(
  song : @song.Song[@pattern.TrackedPatternSnapshot[@score.ScoreEvent]],
) -> Array[OccurrenceEntry] {
  occurrence_entries_with_source(song, (content, origin) => {
    Tracked(content.playback(), (event, _, controls, source) => PlaybackSourcedEvent::{
      event,
      origin,
      source: Some(source),
      controls,
    })
  })
}

///|
fn[S : Entry] append_entry_into(
  result : Array[PlaybackSourcedEvent],
  spec : S,
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
) -> Unit {
  let clipped = spec.clip(arc)
  guard clipped.begin < clipped.end_ else { return }
  spec.query_sourced_into(clipped, onsets_only, result)
}

///|
fn[S : Entry] has_overlapping_entry(
  entries : Array[S],
  num : Int64,
  den : Int64,
  end_num : Int64,
  end_den : Int64,
) -> Bool {
  for entry in entries {
    if entry.overlaps_fraction(num, den, end_num, end_den) {
      return true
    }
  }
  false
}

///|
fn[S : Entry] query_sourced_entries_into(
  entries : Array[S],
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
  result : Array[PlaybackSourcedEvent],
) -> Unit {
  for entry in entries {
    append_entry_into(result, entry, arc, onsets_only)
  }
}
