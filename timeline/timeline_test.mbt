///|
using @timeline {
  type Section,
  type SectionBuildError,
  type Timeline,
  type TimelineBuildError,
  type TimelinePart,
}

///|
fn rat(n : Int64, d : Int64) -> @time.Rational {
  @time.Rational(n, d)
}

///|
fn cycles(n : Int64) -> @time.Rational {
  @time.Rational(n, 1L)
}

///|
fn span(begin : @time.Rational, end_ : @time.Rational) -> @time.Span {
  @time.Span(begin, end_)
}

///|
fn oid(value : String) -> @identity.OccurrenceId {
  @identity.OccurrenceId::from_string(value) catch {
    _ => abort("occurrence id creation failed")
  }
}

///|
fn sid(value : String) -> @identity.SectionId {
  @identity.SectionId::from_string(value) catch {
    _ => abort("section id creation failed")
  }
}

///|
fn lid(value : String) -> @identity.SectionLayerId {
  @identity.SectionLayerId::from_string(value) catch {
    _ => abort("layer id creation failed")
  }
}

///|
fn pat(midi : Double) -> @score.Pattern {
  @score.note(midi)
}

///|
/// A one-layer section of `length` cycles.
fn[C] section(id : String, length : @time.Rational, content : C) -> Section[C] {
  Section(id=sid(id), duration=length, layers=[
    SectionLayer(id=lid("\{id}:main"), content~),
  ]) catch {
    _ => abort("section creation failed")
  }
}

///|
fn[C] at(
  id : String,
  start : @time.Rational,
  section : Section[C],
) -> TimelinePart[C] {
  TimelinePart::at(id=oid(id), start~, section~) catch {
    _ => abort("part creation failed")
  }
}

///|
fn[C] song(parts : Array[TimelinePart[C]]) -> Timeline[C] {
  Timeline(parts~) catch {
    _ => abort("song creation failed")
  }
}

///|
/// Each occurrence as its id and span, in written order.
fn[C] layout(song : Timeline[C]) -> Array[(String, @time.Span)] {
  song.occurrences().iter().map(o => (o.id.0, o.span)).collect()
}

///|
test "parts without a start follow the latest end, in written order" {
  let one = section("one", cycles(1), pat(60.0))
  let two = section("two", cycles(2), pat(62.0))
  let laid_out = song([
    TimelinePart(id=oid("intro"), section=one),
    TimelinePart(id=oid("verse"), section=two),
    // Overlaps the verse; the next implicit part follows its end, not its start.
    at("pad", rat(1L, 2L), two),
    TimelinePart(id=oid("outro"), section=one),
  ])
  @debug.assert_eq(layout(laid_out), [
    ("intro", span(cycles(0), cycles(1))),
    ("verse", span(cycles(1), cycles(3))),
    ("pad", span(rat(1L, 2L), rat(5L, 2L))),
    ("outro", span(cycles(3), cycles(4))),
  ])
  @debug.assert_eq(laid_out.duration(), cycles(4))
}

///|
test "an explicit start leaves a gap, and the song lasts to its latest end" {
  let one = section("one", cycles(1), pat(60.0))
  let laid_out = song([
    TimelinePart(id=oid("first"), section=one),
    at("late", cycles(5), one),
    at("middle", cycles(3), one),
  ])
  @debug.assert_eq(laid_out.duration(), cycles(6))
  // Earliest first, whatever order the parts were written in; covered time
  // is not a gap.
  @debug.assert_eq(laid_out.gap_spans(), [
    span(cycles(1), cycles(3)),
    span(cycles(4), cycles(5)),
  ])
  let contiguous = song([
    TimelinePart(id=oid("a"), section=one),
    TimelinePart(id=oid("b"), section=one),
  ])
  @debug.assert_eq(contiguous.gap_spans(), [])
}

///|
test "a song needs a part, and its parts distinct ids" {
  let one = section("one", cycles(1), pat(60.0))
  let none : Array[TimelinePart[@score.Pattern]] = []
  let empty = try Timeline(parts=none) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  @debug.assert_eq(empty, Some(TimelineBuildError::EmptyTimeline))
  let repeated = try
    Timeline(parts=[
      TimelinePart(id=oid("same"), section=one),
      at("same", cycles(4), one),
    ])
  catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  @debug.assert_eq(
    repeated,
    Some(TimelineBuildError::DuplicateOccurrence("same")),
  )
}

///|
#derive(Debug)
priv struct NegativeNumerator(Int32)

///|
impl @cqc.Arbitrary for NegativeNumerator with fn arbitrary(size, rs) {
  NegativeNumerator(-@cqc.int_range(1, 64, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for NegativeNumerator with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v < 0).map(v => NegativeNumerator(v))
}

///|
#derive(Debug)
priv struct SmallDen(Int32)

///|
impl @cqc.Arbitrary for SmallDen with fn arbitrary(size, rs) {
  SmallDen(@cqc.int_range(1, 16, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SmallDen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => SmallDen(v))
}

///|
#derive(Debug)
priv struct NonNegNumerator(Int32)

///|
impl @cqc.Arbitrary for NonNegNumerator with fn arbitrary(size, rs) {
  NonNegNumerator(@cqc.int_range(0, 15, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for NonNegNumerator with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => NonNegNumerator(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct PartStartCase {
  neg_num : NegativeNumerator
  den : SmallDen
  pos_num : NonNegNumerator
}

///|
test "a part cannot start before the song begins" {
  let one = section("one", cycles(1), pat(60.0))
  @cqc.check(
    (c : PartStartCase) => {
      let den = c.den.0.to_int64()
      let refused = try
        TimelinePart::at(
          id=oid("early"),
          start=rat(c.neg_num.0.to_int64(), den),
          section=one,
        )
      catch {
        NegativeStart => true
      } noraise {
        _ => false
      }
      assert_true(refused)
      let non_neg = rat(c.pos_num.0.to_int64(), den)
      let ok_song = song([at("first", non_neg, one)])
      @debug.assert_eq(ok_song.duration(), non_neg + cycles(1))
      true
    },
    observe=c => {
      [
        @cqc.classify(c.pos_num.0 == 0, "zero start"),
        @cqc.classify(c.den.0 > 1, "fractional start"),
      ]
    },
    count=60,
  )
}

///|
test "a section lasts, plays at a positive rate, and has distinct layers" {
  let build = (
    length : @time.Rational,
    rate : @pattern.TimeScale,
    layers : Array[String],
  ) => {
    try
      Section(
        id=sid("checked"),
        duration=length,
        rate~,
        layers=layers.map(id => SectionLayer(id=lid(id), content=pat(60.0))),
      )
    catch {
      error => Some(error)
    } noraise {
      _ => None
    }
  }
  @debug.assert_eq(
    build(cycles(0), @pattern.TimeScale::unit(), ["main"]),
    Some(SectionBuildError::NonPositiveLength),
  )
  // A non-positive rate cannot be written as a section's rate at all.
  assert_true(
    (Ok(@pattern.TimeScale(rat(-1L, 2L))) catch { e => Err(e) })
    is Err(InvalidTimeScale(_)),
  )
  @debug.assert_eq(
    build(cycles(1), @pattern.TimeScale::unit(), []),
    Some(SectionBuildError::EmptyLayers),
  )
  @debug.assert_eq(
    build(cycles(1), @pattern.TimeScale::unit(), ["lead", "lead"]),
    Some(SectionBuildError::DuplicateLayer("lead")),
  )
  @debug.assert_eq(
    build(rat(1L, 2L), TimeScale(rat(1L, 3L)), ["lead", "pad"]),
    None,
  )
}

///|
test "Timeline::events evaluates layered sections in layer order" {
  let layered = Section(id=sid("section:layered"), duration=cycles(1), layers=[
    SectionLayer(id=lid("layer:lead"), content=pat(60.0)),
    SectionLayer(id=lid("layer:pad"), content=pat(67.0)),
  ])
  let events = song([
    TimelinePart(id=oid("occurrence:layered"), section=layered),
  ]).events(during=span(cycles(0), rat(1L, 100L)))
  @debug.assert_eq(events.map(e => e.value.note.pitch), [60.0, 67.0])
}

///|
test "placed and rated sections map local events onto the song clock" {
  let stacked = @score.stack([@score.note(60.0), @score.note(67.0)])
  let fast = Section(
    id=sid("section:exact"),
    duration=cycles(1),
    rate=TimeScale(cycles(2)),
    layers=[SectionLayer(id=lid("layer:exact"), content=stacked)],
  )
  let arc = span(rat(13L, 4L), rat(15L, 4L))
  let events = song([at("occurrence:exact", cycles(3), fast)]).events(
    during=arc,
  )
  @debug.assert_eq(events.length(), 4)
  let c_events = events.filter(e => e.value.note.pitch == 60.0)
  let g_events = events.filter(e => e.value.note.pitch == 67.0)
  for group in [c_events, g_events] {
    @debug.assert_eq(group.length(), 2)
    @debug.assert_eq(group[0].whole, span(cycles(3), rat(7L, 2L)))
    @debug.assert_eq(group[1].whole, span(rat(7L, 2L), cycles(4)))
    @debug.assert_eq(group[0].part.start, arc.start)
    @debug.assert_eq(group[1].part.end, arc.end)
  }
}

///|
test "song events evaluate controls on the song clock" {
  let pattern = @score.note(60.0).gain(0.75).pan(-0.25)
  let fast = Section(
    id=sid("section:bus"),
    duration=cycles(1),
    rate=TimeScale(cycles(2)),
    layers=[SectionLayer(id=lid("layer:bus"), content=pattern)],
  )
  let events = song([at("occurrence:bus", cycles(3), fast)]).events(
    during=span(rat(13L, 4L), rat(7L, 2L)),
  )
  @debug.assert_eq(events.length(), 1)
  @debug.assert_eq(events[0].whole, span(cycles(3), rat(7L, 2L)))
  @debug.assert_eq(events[0].value.controls.get(Gain), Some(0.75))
  @debug.assert_eq(events[0].value.controls.get(Pan), Some(-0.25))
}

///|
test "map turns every section once and keeps the layout" {
  let verse = section("verse", cycles(2), 60)
  let chorus = section("chorus", cycles(1), 64)
  let original = song([
    at("v1", cycles(0), verse),
    at("c1", cycles(2), chorus),
    at("v2", cycles(3), verse),
  ])
  let mut calls = 0
  let mapped = original.map(midi => {
    calls += 1
    "note \{midi}"
  })
  // `verse` is shared by two occurrences and turned once.
  assert_eq(calls, 2)
  assert_eq(mapped.duration(), cycles(5))
  let occurrences = mapped.occurrences()
  assert_eq(
    occurrences.map(o => (o.id.0, o.span, o.section.layers()[0].content)),
    [
      ("v1", span(cycles(0), cycles(2)), "note 60"),
      ("c1", span(cycles(2), cycles(3)), "note 64"),
      ("v2", span(cycles(3), cycles(5)), "note 60"),
    ],
  )
  assert_true(physical_equal(occurrences[0].section, occurrences[2].section))
}

///|
#derive(Debug)
priv struct BackoffCycles(Int32)

///|
impl @cqc.Arbitrary for BackoffCycles with fn arbitrary(size, rs) {
  BackoffCycles(
    @cqc.frequency([
      (1, @cqc.pure(0)),
      (4, @cqc.int_range(1, 999, inclusive=true)),
    ]).run(size, rs),
  )
}

///|
impl @cqc.Shrink for BackoffCycles with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => BackoffCycles(v))
}

///|
#derive(Debug)
priv struct ExtraOverflowCycles(Int32)

///|
impl @cqc.Arbitrary for ExtraOverflowCycles with fn arbitrary(size, rs) {
  ExtraOverflowCycles(@cqc.int_range(1, 1000, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for ExtraOverflowCycles with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 1)
  .map(v => ExtraOverflowCycles(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct DurationOverflowCase {
  backoff : BackoffCycles
  extra : ExtraOverflowCycles
}

///|
test "Song rejects parts whose start + length overflows Int64" {
  let max_val = 9223372036854775807L
  @cqc.check(
    (c : DurationOverflowCase) => {
      let backoff = c.backoff.0.to_int64()
      let start_cycles = backoff + c.extra.0.to_int64()
      let huge = section("huge", cycles(max_val - backoff), pat(60.0))
      let overflow = try
        Timeline(parts=[at("p1", cycles(start_cycles), huge)])
      catch {
        error => Some(error)
      } noraise {
        _ => None
      }
      @debug.assert_eq(overflow, Some(TimelineBuildError::DurationOverflow))
      true
    },
    observe=c => {
      [@cqc.classify(c.backoff.0 == 0, "exact Int64::max_value length")]
    },
    count=60,
  )
}
