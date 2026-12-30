///|
test "arranging the same section twice preserves its content and names both uses" {
  let verse = @timeline.section("verse", @score.note(60.0), cycles=2)
  let chorus = @timeline.section("chorus", @score.sound("bd"))
  let sections = [verse, chorus, verse]
  let song = @timeline.arrange(sections)
  sections.clear()
  let parts = song.occurrences()
  assert_eq(song.duration(), @time.Rational::from_int(5))
  assert_eq(parts[1].start(), @time.Rational::from_int(2))
  assert_eq(parts[2].start(), @time.Rational::from_int(3))
  assert_true(physical_equal(parts[0].section, parts[2].section))
  assert_true(parts[0].id != parts[2].id)
  let shorter = @timeline.arrange([verse, verse])
  assert_eq(parts[0].id, shorter.occurrences()[0].id)
  assert_eq(parts[2].id, shorter.occurrences()[1].id)
  let events = song.events()
  assert_eq(events.length(), 5)
  assert_eq(events.map(e => e.value.note.sound.name()), [
    "triangle", "triangle", "bd", "triangle", "triangle",
  ])
}

///|
test "a solo keeps both gaps and chooses one use of a repeated section" {
  let verse = @timeline.section("verse", @score.note(60))
  let song = @timeline.arrange([verse, verse, verse], bpm=91.5)
  let parts = song.occurrences()
  let middle = song.solo(parts[1].id).unwrap()
  assert_eq(middle.bpm(), song.bpm())
  assert_eq(middle.duration(), song.duration())
  assert_eq(middle.occurrences().length(), 1)
  assert_eq(middle.occurrences()[0].id, parts[1].id)
  assert_true(middle.solo(parts[2].id) is None)
  assert_eq(middle.gap_spans(), [parts[0].span, parts[2].span])
  assert_eq(song.occurrences().length(), 3)
  assert_true(song.gap_spans().is_empty())
}

///|
test "a section has a valid name and positive duration, and an arrangement has music" {
  try @timeline.section("", @score.rest()) catch {
    @timeline.SectionBuildError::EmptyName => ()
    error => raise error
  } noraise {
    _ => fail("empty name")
  }
  for cycles in [0, -1] {
    try @timeline.section("verse", @score.rest(), cycles~) catch {
      @timeline.SectionBuildError::NonPositiveLength => ()
      error => raise error
    } noraise {
      _ => fail("nonpositive length")
    }
  }
  let empty : Array[@timeline.Section[@score.Pattern]] = []
  try @timeline.arrange(empty) catch {
    @timeline.TimelineBuildError::EmptyTimeline => ()
    error => raise error
  } noraise {
    _ => fail("empty arrangement")
  }
}

///|
test "a tempo marking must be positive and finite" {
  let verse = @timeline.section("verse", @score.note(60))
  for bpm in [0.0, -1.0, 0.0 / 0.0, 1.0 / 0.0] {
    try @timeline.arrange([verse], bpm~) catch {
      InvalidBpm => ()
      e => raise e
    } noraise {
      _ => fail("invalid tempo \{bpm}")
    }
  }
  assert_eq(@timeline.arrange([verse]).bpm(), None)
}

///|
test "Timeline::events reads the full arrangement by default and RepeatingTimeline::events wraps across passes" {
  let verse = @timeline.section("verse", @score.note(60.0), cycles=2)
  let chorus = @timeline.section("chorus", @score.note(67.0))
  let song = @timeline.arrange([verse, chorus])
  let all = song.events()
  assert_eq(all.length(), 3)
  assert_eq(all.map(e => e.value.note.pitch), [60.0, 60.0, 67.0])
  let two_passes = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(6),
  )
  let looped = song.repeat().events(during=two_passes)
  assert_eq(looped.length(), 6)
  assert_eq(looped.map(e => e.value.note.pitch), [
    60.0, 60.0, 67.0, 60.0, 60.0, 67.0,
  ])
}
