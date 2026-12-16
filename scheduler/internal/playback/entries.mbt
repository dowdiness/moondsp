///|
priv struct LoopEntry {
  key : String
  body : @pattern.Pat[@score.ScoreEvent]
  period : @pattern.Period
  pattern : @pattern.PlaybackSource[@score.ScoreEvent]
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
/// Keep the event and its authored source together through placement.
fn @pattern.PlaybackSource::query_into(
  self : @pattern.PlaybackSource[@score.ScoreEvent],
  arc : @pattern.TimeSpan,
  onsets_only : Bool,
  at~ : @pattern.Placement = @pattern.Placement(),
  song? : @song.SongEventOrigin,
  material_start~ : @time.Rational = zero,
  out : Array[PlaybackSourcedEvent],
) -> Unit raise @pattern.QueryError {
  let onsets = if onsets_only { Some(arc) } else { None }
  fn origin(path : @pattern.PatternNodePath) -> @model.VoiceOrigin {
    match song {
      Some(value) => Song(value)
      None => Pattern(path)
    }
  }
  match self {
    Untracked(entry) =>
      entry.query_into(
        arc,
        at~,
        onsets?,
        item => {
          item: Untracked(item),
          material_start,
          origin: origin(item.pattern_node_path()),
        },
        out,
      )
    Tracked(entry) =>
      entry.query_into(
        arc,
        at~,
        onsets?,
        item => {
          item: Tracked(item),
          material_start,
          origin: origin(item.pattern_node_path()),
        },
        out,
      )
  }
}

///|
priv struct OccurrenceEntry {
  span : @pattern.TimeSpan
  content : @pattern.PlaybackSource[@score.ScoreEvent]
  origin : @song.SongEventOrigin
  section : @pattern.Placement
}

///|
/// Clip the query in song time. Apply the composed placement once to the
/// snapshot event so that its controls and observed source never drift apart.
fn query_occurrences(
  entries : Array[OccurrenceEntry],
  arc : @pattern.TimeSpan,
  offset : @time.Rational,
  onsets_only : Bool,
  out : Array[PlaybackSourcedEvent],
) -> Unit raise @pattern.QueryError {
  let lap = @pattern.Placement(origin=offset)
  let song_arc = lap.to_local_time(arc)
  for entry in entries {
    guard entry.span.intersect(song_arc) is Some(clipped) else { continue }
    entry.content.query_into(
      entry.section.to_local_time(clipped),
      onsets_only,
      at=entry.section.then(lap),
      song=entry.origin,
      material_start=offset,
      out,
    )
  }
}

///|
fn[O] loop_entries(
  pattern : @pattern.LoopingPattern[@score.ScoreEvent, O],
) -> Array[LoopEntry] {
  pattern
  .entries()
  .map(pair => {
    let (handle, period) = pair
    let body = handle.pat()
    {
      key: body.entry_key(),
      body,
      period,
      pattern: handle.for_renderer(),
      delay: zero,
    }
  })
}

///|
fn[O] occurrence_entries(
  song : @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, O]],
) -> Array[OccurrenceEntry] {
  song
  .entries()
  .map(entry => {
    span: @pattern.TimeSpan(entry.start(), entry.end_()),
    content: entry.content().for_renderer(),
    origin: entry.origin(),
    section: entry.placement(),
  })
}
