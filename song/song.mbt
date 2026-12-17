///|
#derive(Eq, Debug)
pub(all) suberror SongBuildError {
  EmptySong
  /// An authored tempo must be positive and finite.
  InvalidBpm
  /// Two parts share this occurrence id.
  DuplicateOccurrence(String)
  /// Adding a part's length to its start overflowed Int64.
  DurationOverflow
}

///|
/// A start before cycle 0, where every song begins: nothing can play there.
#derive(Eq, Debug)
pub(all) suberror NegativeStart

///|
/// One placement of a section in a song. A part without a start begins where
/// the parts before it end; one with a start may leave a gap or overlap.
pub struct SongPart[C] {
  priv id : @identity.OccurrenceId
  priv start : @time.Rational?
  priv section : Section[C]
}

///|
pub fn[C] SongPart::SongPart(
  id~ : @identity.OccurrenceId,
  section~ : Section[C],
) -> SongPart[C] {
  { id, start: None, section, }
}

///|
/// A part starting at `start`, or `NegativeStart` before the song begins.
pub fn[C] SongPart::at(
  id~ : @identity.OccurrenceId,
  start~ : @time.Rational,
  section~ : Section[C],
) -> SongPart[C] raise NegativeStart {
  guard start >= @time.Rational::from_int(0) else { raise NegativeStart }
  { id, start: Some(start), section, }
}

///|
/// Where a part landed: its section over a span of song time.
pub struct SectionOccurrence[C] {
  priv id : @identity.OccurrenceId
  priv section : Section[C]
  priv span : @pattern.TimeSpan
}

///|
pub fn[C] SectionOccurrence::id(
  self : SectionOccurrence[C],
) -> @identity.OccurrenceId {
  self.id
}

///|
pub fn[C] SectionOccurrence::section(self : SectionOccurrence[C]) -> Section[C] {
  self.section
}

///|
pub fn[C] SectionOccurrence::span(
  self : SectionOccurrence[C],
) -> @pattern.TimeSpan {
  self.span
}

///|
pub fn[C] SectionOccurrence::start(
  self : SectionOccurrence[C],
) -> @time.Rational {
  self.span.begin
}

///|
pub fn[C] SectionOccurrence::end_(
  self : SectionOccurrence[C],
) -> @time.Rational {
  self.span.end_
}

///|
/// Move this placement on the musical timeline without changing its identity,
/// length, or section. `None` means the shifted span cannot be placed.
pub fn[C] SectionOccurrence::checked_shift(
  self : SectionOccurrence[C],
  offset : @time.Rational,
) -> SectionOccurrence[C]? {
  guard offset.num != 0L else { return Some(self) }
  guard self.start().checked_add(offset) is Some(start) &&
    start.num >= 0L &&
    self.end_().checked_add(offset) is Some(end_) else {
    return None
  }
  Some({ ..self, span: @pattern.TimeSpan(start, end_), })
}

///|
/// An arrangement of sections over song time, from cycle 0 to `duration`.
///
/// `Song` is generic over the section content `C` (ADR-0021); only
/// the projection to playback entries looks inside it.
pub struct Song[C] {
  priv occurrences : Array[SectionOccurrence[C]]
  priv duration : @time.Rational
  priv bpm : Double?
}

///|
/// Play sections in order. Each use of the same section gets its own
/// occurrence id, stable when unrelated sections are inserted or moved.
pub fn[C] arrange(
  sections : Array[Section[C]],
  bpm? : Double,
) -> Song[C] raise SongBuildError {
  let uses : Map[String, Int32] = Map([])
  let parts = sections.map(section => {
    let name = section.id().value()
    let n = uses.get(name).unwrap_or(0) + 1
    uses[name] = n
    // The name is already an id. A colon and digits preserve that grammar.
    let id = @identity.OccurrenceId::from_string("\{name}:\{n}") catch {
      _ => abort("a numbered section id is a valid occurrence id")
    }
    SongPart(id~, section~)
  })
  Song(parts~, bpm?)
}

///|
/// The song `parts` lay out in order, or `SongBuildError` when there is no
/// part or two parts share an id. A song ends after its beginning: it has a
/// part, every start is at or after 0, and every section lasts.
pub fn[C] Song::Song(
  parts~ : Array[SongPart[C]],
  bpm? : Double,
) -> Song[C] raise SongBuildError {
  guard !parts.is_empty() else { raise EmptySong }
  if bpm is Some(value) && !(value > 0.0 && value.is_finite()) {
    raise InvalidBpm
  }
  let occurrences : Array[SectionOccurrence[C]] = []
  let ids : Map[String, Bool] = Map([])
  let mut cursor = @time.Rational::from_int(0)
  for part in parts {
    let id = part.id.value()
    if ids.contains(id) {
      raise DuplicateOccurrence(id)
    }
    ids[id] = true
    let start = part.start.unwrap_or(cursor)
    guard start.checked_add(part.section.length_cycles()) is Some(end_) else {
      raise DurationOverflow
    }
    occurrences.push({
      id: part.id,
      section: part.section,
      span: @pattern.TimeSpan(start, end_),
    })
    if end_ > cursor {
      cursor = end_
    }
  }
  { occurrences, duration: cursor, bpm, }
}

///|
/// This song with each section's content turned into what `f` returns. A
/// section that several occurrences share is turned once, so they still share
/// its new content.
pub fn[C, D] Song::map(self : Song[C], f : (C) -> D raise?) -> Song[D] raise? {
  let turned : Array[(Section[C], Section[D])] = []
  let occurrences : Array[SectionOccurrence[D]] = []
  for occurrence in self.occurrences {
    let original = occurrence.section
    let section = match
      turned.search_by(pair => physical_equal(pair.0, original)) {
      Some(index) => turned[index].1
      None => {
        let section = original.map(f)
        turned.push((original, section))
        section
      }
    }
    occurrences.push({ id: occurrence.id, section, span: occurrence.span, })
  }
  { occurrences, duration: self.duration, bpm: self.bpm, }
}

///|
/// The tempo written in the song, before rounding to a playback clock.
/// Absence lets the musician choose the tempo when they play it.
pub fn[C] Song::bpm(self : Song[C]) -> Double? {
  self.bpm
}

///|
pub fn[C] Song::duration(self : Song[C]) -> @time.Rational {
  self.duration
}

///|
/// A song that repeats as a whole, including the gaps between sections.
pub struct RepeatingSong[C](Song[C])

///|
/// Repeat this arrangement indefinitely. The original song stays finite.
pub fn[C] Song::repeat(self : Song[C]) -> RepeatingSong[C] {
  RepeatingSong(self)
}

///|
/// The occurrences in the order their parts were written.
pub fn[C] Song::occurrences(self : Song[C]) -> ArrayView[SectionOccurrence[C]] {
  self.occurrences[:]
}

///|
/// Hear one occurrence in place. Keep the song's tempo, start and full
/// duration so the solo lines up with the mix. An unknown id has no solo.
pub fn[C] Song::solo(self : Song[C], id : @identity.OccurrenceId) -> Song[C]? {
  for part in self.occurrences {
    if part.id == id {
      return Some({ ..self, occurrences: [part], })
    }
  }
  None
}

///|
/// The song time no occurrence covers, earliest first.
pub fn[C] Song::gap_spans(self : Song[C]) -> Array[@pattern.TimeSpan] {
  let spans = self.occurrences.map(occurrence => occurrence.span)
  spans.sort_by((left, right) => left.begin.compare(right.begin))
  let result : Array[@pattern.TimeSpan] = []
  let mut cursor = @time.Rational::from_int(0)
  for span in spans {
    if cursor < span.begin {
      result.push(@pattern.TimeSpan(cursor, span.begin))
    }
    if span.end_ > cursor {
      cursor = span.end_
    }
  }
  if cursor < self.duration {
    result.push(@pattern.TimeSpan(cursor, self.duration))
  }
  result
}

///|
/// The canonical playback entries: every content entry of every layer of
/// every occurrence, in song order.
pub fn[O] Song::entries(
  self : Song[@pattern.PatternSnapshot[@score.ScoreEvent, O]],
) -> Array[SongEntry[O]] {
  self.entries_from(snapshot => snapshot)
}

///|
/// Walk the original arrangement, reading the pattern for each layer.
/// Source origins and placement remain attached to every entry.
pub fn[C, O] Song::entries_from(
  self : Song[C],
  snapshot : (C) -> @pattern.PatternSnapshot[@score.ScoreEvent, O],
) -> Array[SongEntry[O]] {
  let result = []
  for occurrence in self.occurrences {
    let section = occurrence.section
    let span = occurrence.span
    let rate = section.rate
    for layer in section.layers {
      let origin = SongEventOrigin(
        occurrence=occurrence.id,
        section=section.id,
        layer=layer.id,
      )
      for content in snapshot(layer.content).entries() {
        result.push(SongEntry::{ span, rate, origin, content, })
      }
    }
  }
  result
}

///|
/// One member of a section layer at a specific occurrence.
pub struct SongEntry[O] {
  priv span : @pattern.TimeSpan
  priv rate : @pattern.TimeScale
  priv origin : SongEventOrigin
  priv content : @pattern.PlaybackEntry[@score.ScoreEvent, O]
}

///|
pub fn[O] SongEntry::content(
  self : SongEntry[O],
) -> @pattern.PlaybackEntry[@score.ScoreEvent, O] {
  self.content
}

///|
/// Where the content's time sits in song time: the occurrence's start and
/// its section's rate.
pub fn[O] SongEntry::placement(self : SongEntry[O]) -> @pattern.Placement {
  @pattern.Placement(origin=self.span.begin, rate=self.rate)
}

///|
pub fn[O] SongEntry::origin(self : SongEntry[O]) -> SongEventOrigin {
  self.origin
}

///|
/// The entry's pattern at its section's rate, in occurrence-local time.
pub fn[O] SongEntry::body(
  self : SongEntry[O],
) -> @pattern.Pat[@score.ScoreEvent] {
  self.content.pat().fast(self.rate)
}

///|
pub fn[O] SongEntry::start(self : SongEntry[O]) -> @time.Rational {
  self.span.begin
}

///|
pub fn[O] SongEntry::end_(self : SongEntry[O]) -> @time.Rational {
  self.span.end_
}

///|
/// Which occurrence, section and layer a song event comes from.
#derive(Eq, Debug)
pub struct SongEventOrigin {
  priv occurrence : @identity.OccurrenceId
  priv section : @identity.SectionId
  priv layer : @identity.SectionLayerId
}

///|
fn SongEventOrigin::SongEventOrigin(
  occurrence~ : @identity.OccurrenceId,
  section~ : @identity.SectionId,
  layer~ : @identity.SectionLayerId,
) -> SongEventOrigin {
  { occurrence, section, layer, }
}

///|
pub fn SongEventOrigin::occurrence(
  self : SongEventOrigin,
) -> @identity.OccurrenceId {
  self.occurrence
}

///|
pub fn SongEventOrigin::section(self : SongEventOrigin) -> @identity.SectionId {
  self.section
}

///|
pub fn SongEventOrigin::layer(
  self : SongEventOrigin,
) -> @identity.SectionLayerId {
  self.layer
}

///|
pub extend SongBuildError with Debug::{to_repr}

///|
pub extend SongBuildError with Eq::{not_equal, equal}

///|
pub extend NegativeStart with Eq::{not_equal, equal}

///|
pub extend NegativeStart with Debug::{to_repr}

///|
pub extend SongEventOrigin with Debug::{to_repr}

///|
pub extend SongEventOrigin with Eq::{not_equal, equal}
