///|
test "exports multi-voice timed notes with exact meter projection" {
  let notes = @phrase_export.export_phrase(
    bpm=120.0,
    sample_rate_hz=48000.0,
    cycles=1,
  )
  // 1 bass + 3 pluck notes (slot 1 is a rest)
  assert_eq(notes.length(), 4)
  // Bass uses default root pitch (36) at frame 0
  let bass = notes.filter(n => n.sound == "bass")
  assert_eq(bass.length(), 1)
  assert_eq(bass[0].frame, 0L)
  assert_eq(bass[0].midi, 36)
  assert_eq(bass[0].gain, 0.8)
  assert_eq(bass[0].pan, -0.2)
  // Lead notes at 0/4, 2/4, 3/4 of a 2-second cycle (120 BPM => 96000 frames/cycle)
  let lead = notes.filter(n => n.sound == "pluck")
  assert_eq(lead.length(), 3)
  assert_eq(lead[0].frame, 0L)
  assert_eq(lead[0].midi, 60)
  assert_eq(lead[0].gain, 0.5)
  assert_eq(lead[0].pan, 0.25)
  assert_eq(lead[1].frame, 48000L)
  assert_eq(lead[1].midi, 64)
  assert_eq(lead[1].gain, 1.0)
  assert_eq(lead[2].frame, 72000L)
  assert_eq(lead[2].midi, 67)
  assert_eq(lead[2].gain, 1.0)
}

///|
test "one reader answers several cycles and a part of a cycle" {
  let reader = @score.ScoreReader(@phrase_export.sample_phrase())

  // Two full cycles double the event count
  let two_cycles = reader.events(
    during=@time.Span(@time.Rational::zero(), @time.Rational::from_int(2)),
  )
  assert_eq(two_cycles.length(), 8)

  // Partial span [5/8, 1) clips part while keeping whole intact
  let partial = reader.events(
    during=@time.Span(@time.Rational(5L, 8L), @time.Rational::one()),
  )
  assert_true(partial.length() >= 2)
  for ev in partial {
    assert_true(ev.part.start >= @time.Rational(5L, 8L))
    assert_true(ev.part.end <= @time.Rational::one())
  }

  // One cycle is one bass note and three plucked ones
  let one_cycle = reader.events()
  let bass = one_cycle.filter(event => event.value.note.sound.name() == "bass")
  assert_eq(bass.map(event => event.value.note.pitch), [36.0])
  assert_eq(one_cycle.length(), 4)
}

///|
test "reads a song of several sections without internal anchors" {
  let intro = @score.SongSection(
    start=@time.Rational::zero(),
    end=@time.Rational::one(),
    pattern=@score.Pattern::play(@palette.kick),
  )
  let body = @score.SongSection(
    start=@time.Rational::one(),
    end=@time.Rational::from_int(2),
    pattern=@phrase_export.sample_phrase(),
  )
  let reader = @score.ScoreReader::of_song(
    [intro, body],
    duration=@time.Rational::from_int(2),
    repeat=true,
  )
  let events = reader.events(
    during=@time.Span(@time.Rational::zero(), @time.Rational::from_int(2)),
  )
  // 1 kick in cycle 0 + 4 events in cycle 1
  assert_eq(events.length(), 5)
}
