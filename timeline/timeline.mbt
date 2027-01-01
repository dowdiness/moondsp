///|
#derive(Eq, Debug)
pub(all) suberror TimelineBuildError {
  EmptyTimeline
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
struct TimelinePart[C] {
  id : @identity.OccurrenceId
  start : @time.Rational?
  section : Section[C]
}

///|
pub fn[C] TimelinePart::TimelinePart(
  id~ : @identity.OccurrenceId,
  section~ : Section[C],
) -> TimelinePart[C] {
  { id, start: None, section, }
}

///|
/// A part starting at `start`, or `NegativeStart` before the song begins.
pub fn[C] TimelinePart::at(
  id~ : @identity.OccurrenceId,
  start~ : @time.Rational,
  section~ : Section[C],
) -> TimelinePart[C] raise NegativeStart {
  guard start >= @time.Rational::from_int(0) else { raise NegativeStart }
  { id, start: Some(start), section, }
}

///|
/// Where a part landed: its section over a span of song time.
pub struct SectionOccurrence[C] {
  id : @identity.OccurrenceId
  section : Section[C]
  span : @time.Span
}

///|
pub fn[C] SectionOccurrence::start(
  self : SectionOccurrence[C],
) -> @time.Rational {
  self.span.start
}

///|
pub fn[C] SectionOccurrence::end(self : SectionOccurrence[C]) -> @time.Rational {
  self.span.end
}

///|
/// An arrangement of sections over song time, from cycle 0 to `duration`.
///
/// It is generic over the section content `C`; only
/// compilation via `Timeline::compile` looks inside it.
struct Timeline[C] {
  occurrences : Array[SectionOccurrence[C]]
  duration : @time.Rational
  bpm : Double?
}

///|
/// Play sections in order. Each use of the same section gets its own
/// occurrence id, stable when unrelated sections are inserted or moved.
pub fn[C] arrange(
  sections : Array[Section[C]],
  bpm? : Double,
) -> Timeline[C] raise TimelineBuildError {
  let uses : Map[String, Int32] = Map([])
  let parts = sections.map(section => {
    let name = section.id().0
    let n = uses.get(name).unwrap_or(0) + 1
    uses[name] = n
    // The name is already an id. A colon and digits preserve that grammar.
    let id = @identity.OccurrenceId::from_string("\{name}:\{n}") catch {
      _ => abort("a numbered section id is a valid occurrence id")
    }
    TimelinePart(id~, section~)
  })
  Timeline(parts~, bpm?)
}

///|
/// The song `parts` lay out in order, or `TimelineBuildError` when there is no
/// part or two parts share an id. A song ends after its beginning: it has a
/// part, every start is at or after 0, and every section lasts.
pub fn[C] Timeline::Timeline(
  parts~ : Array[TimelinePart[C]],
  bpm? : Double,
) -> Timeline[C] raise TimelineBuildError {
  guard !parts.is_empty() else { raise EmptyTimeline }
  if bpm is Some(value) && !(value > 0.0 && value.is_finite()) {
    raise InvalidBpm
  }
  let occurrences : Array[SectionOccurrence[C]] = []
  let ids : Map[String, Bool] = Map([])
  let mut cursor = @time.Rational::from_int(0)
  for part in parts {
    let id = part.id.0
    if ids.contains(id) {
      raise DuplicateOccurrence(id)
    }
    ids[id] = true
    let start = part.start.unwrap_or(cursor)
    let end_ = start.add_checked(part.section.duration()) catch {
      _ => raise DurationOverflow
    }
    occurrences.push({
      id: part.id,
      section: part.section,
      span: @time.Span(start, end_),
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
pub fn[C, D] Timeline::map(
  self : Timeline[C],
  f : (C) -> D raise?,
) -> Timeline[D] raise? {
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
pub fn[C] Timeline::bpm(self : Timeline[C]) -> Double? {
  self.bpm
}

///|
pub fn[C] Timeline::duration(self : Timeline[C]) -> @time.Rational {
  self.duration
}

///|
/// A song that repeats as a whole, including the gaps between sections.
pub struct RepeatingTimeline[C](Timeline[C])

///|
/// Repeat this arrangement indefinitely. The original song stays finite.
pub fn[C] Timeline::repeat(self : Timeline[C]) -> RepeatingTimeline[C] {
  RepeatingTimeline(self)
}

///|
fn Timeline::read(
  self : Timeline[@score.Pattern],
  repeat~ : Bool,
) -> @score.ScoreReader {
  let sections = []
  for occurrence in self.occurrences {
    let { start, end, } = occurrence.span
    let { rate, layers, .. } = occurrence.section
    for layer in layers {
      sections.push(
        @score.SongSection(start~, end~, rate~, pattern=layer.content),
      )
    }
  }
  @score.ScoreReader::of_song(sections, duration=self.duration, repeat~)
}

///|
/// Make this arrangement ready to be read as often as wanted.
pub fn Timeline::reader(self : Timeline[@score.Pattern]) -> @score.ScoreReader {
  self.read(repeat=false)
}

///|
/// Make this repeating arrangement ready to be read as often as wanted.
pub fn RepeatingTimeline::reader(
  self : RepeatingTimeline[@score.Pattern],
) -> @score.ScoreReader {
  self.0.read(repeat=true)
}

///|
/// Read the full song, or a chosen span, with each control sampled at the
/// start of the event's visible part. For repeated queries, keep a `reader()`.
pub fn Timeline::events(
  self : Timeline[@score.Pattern],
  during~ : @time.Span = @time.Span(@time.Rational::zero(), self.duration),
) -> Array[@score.EvaluatedEvent] raise @score.ScoreQueryError {
  self.reader().events(during~)
}

///|
/// Read events from this repeating song over `during`, with each control
/// sampled at the start of the event's visible part. For repeated queries,
/// keep a `reader()`.
pub fn RepeatingTimeline::events(
  self : RepeatingTimeline[@score.Pattern],
  during~ : @time.Span,
) -> Array[@score.EvaluatedEvent] raise @score.ScoreQueryError {
  self.reader().events(during~)
}

///|
/// The occurrences in the order their parts were written.
pub fn[C] Timeline::occurrences(
  self : Timeline[C],
) -> ArrayView[SectionOccurrence[C]] {
  self.occurrences[:]
}

///|
/// Hear one occurrence in place. Keep the song's tempo, start and full
/// duration so the solo lines up with the mix. An unknown id has no solo.
pub fn[C] Timeline::solo(
  self : Timeline[C],
  id : @identity.OccurrenceId,
) -> Timeline[C]? {
  for part in self.occurrences {
    if part.id == id {
      return Some({ ..self, occurrences: [part], })
    }
  }
  None
}

///|
/// The song time no occurrence covers, earliest first.
pub fn[C] Timeline::gap_spans(self : Timeline[C]) -> Array[@time.Span] {
  let spans = self.occurrences.map(occurrence => occurrence.span)
  spans.sort_by((left, right) => Compare::compare(left.start, right.start))
  let result : Array[@time.Span] = []
  let mut cursor = @time.Rational::from_int(0)
  for span in spans {
    if cursor < span.start {
      result.push(@time.Span(cursor, span.start))
    }
    if span.end > cursor {
      cursor = span.end
    }
  }
  if cursor < self.duration {
    result.push(@time.Span(cursor, self.duration))
  }
  result
}
