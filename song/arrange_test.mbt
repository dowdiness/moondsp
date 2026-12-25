///|
test "arranging the same section twice preserves its content and names both uses" {
  let verse = @song.section("verse", @score.note(60.0), cycles=2)
  let chorus = @song.section("chorus", @score.sound("bd"))
  let sections = [verse, chorus, verse]
  let song = @song.arrange(sections)
  sections.clear()
  let parts = song.occurrences()
  assert_eq(song.duration(), @time.Rational::from_int(5))
  assert_eq(parts[1].start(), @time.Rational::from_int(2))
  assert_eq(parts[2].start(), @time.Rational::from_int(3))
  assert_true(physical_equal(parts[0].section(), parts[2].section()))
  assert_true(parts[0].id() != parts[2].id())
  let shorter = @song.arrange([verse, verse])
  assert_eq(parts[0].id(), shorter.occurrences()[0].id())
  assert_eq(parts[2].id(), shorter.occurrences()[1].id())
  let entries = song.entries_from(p => try! p.expr().to_snapshot())
  assert_eq(entries.length(), 3)
  for index, entry in entries {
    assert_eq(entry.origin().occurrence(), parts[index].id())
    assert_eq(entry.start(), parts[index].start())
    assert_eq(entry.end(), parts[index].end())
  }
}

///|
test "a solo keeps both gaps and chooses one use of a repeated section" {
  let verse = @song.section("verse", @score.note(60))
  let song = @song.arrange([verse, verse, verse], bpm=91.5)
  let parts = song.occurrences()
  let middle = song.solo(parts[1].id()).unwrap()
  assert_eq(middle.bpm(), song.bpm())
  assert_eq(middle.duration(), song.duration())
  assert_eq(middle.occurrences().length(), 1)
  assert_eq(middle.occurrences()[0].id(), parts[1].id())
  assert_true(middle.solo(parts[2].id()) is None)
  assert_eq(middle.gap_spans(), [parts[0].span(), parts[2].span()])
  assert_eq(song.occurrences().length(), 3)
  assert_true(song.gap_spans().is_empty())
}

///|
test "a section has a valid name and positive duration, and an arrangement has music" {
  try @song.section("", @score.rest()) catch {
    @song.SectionBuildError::EmptyName => ()
    error => raise error
  } noraise {
    _ => fail("empty name")
  }
  for cycles in [0, -1] {
    try @song.section("verse", @score.rest(), cycles~) catch {
      @song.SectionBuildError::NonPositiveLength => ()
      error => raise error
    } noraise {
      _ => fail("nonpositive length")
    }
  }
  let empty : Array[@song.Section[@score.Pattern]] = []
  try @song.arrange(empty) catch {
    @song.SongBuildError::EmptySong => ()
    error => raise error
  } noraise {
    _ => fail("empty arrangement")
  }
}

///|
test "a tempo marking must be positive and finite" {
  let verse = @song.section("verse", @score.note(60))
  for bpm in [0.0, -1.0, 0.0 / 0.0, 1.0 / 0.0] {
    try @song.arrange([verse], bpm~) catch {
      InvalidBpm => ()
      e => raise e
    } noraise {
      _ => fail("invalid tempo \{bpm}")
    }
  }
  assert_eq(@song.arrange([verse]).bpm(), None)
}

///|
test "Song::events reads the full arrangement by default and RepeatingSong::events wraps across passes" {
  let verse = @song.section("verse", @score.note(60.0), cycles=2)
  let chorus = @song.section("chorus", @score.note(67.0))
  let song = @song.arrange([verse, chorus])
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
