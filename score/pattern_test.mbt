///|
test "a first cycle is a fresh list of notes with silence left in place" {
  let phrase = @score.sequence([@score.note(60), @score.rest(), @score.note(67)])
  let notes = phrase.events()
  assert_eq(notes.length(), 2)
  assert_eq(notes[1].part.begin, @time.Rational(2L, 3L))
  notes.clear()
  let first = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let whole = phrase.events(during=first)
  assert_eq(whole.length(), 2)
  let again = phrase.events()
  assert_eq(again.length(), whole.length())
  for i, event in again {
    assert_eq(event.part, whole[i].part)
    assert_eq(event.whole, whole[i].whole)
    assert_eq(event.value, whole[i].value)
  }
  let late = @pattern.TimeSpan(
    @time.Rational(5L, 6L),
    @time.Rational::from_int(1),
  )
  let clipped = phrase.events(during=late)
  assert_eq(clipped.length(), 1)
  assert_eq(clipped[0].whole, whole[1].whole)
  assert_eq(clipped[0].part, late)
}

///|
test "a sound plays at its root pitch or at the one written" {
  fn played(pattern : @score.Pattern) -> Array[(String, Double)] raise {
    pattern
    .events()
    .map(event => (event.value.note.sound.name(), event.value.note.pitch))
  }

  @debug.assert_eq(played(@score.sound("bd")), [("bd", 60.0)])
  @debug.assert_eq(played(@score.sound("ping")), [("ping", 69.0)])
  @debug.assert_eq(played(@score.sound("ping", pitch=72)), [("ping", 72.0)])
  @debug.assert_eq(played(@score.play(@sound.bass)), [("bass", 36.0)])
  @debug.assert_eq(played(@score.play(@sound.bass, pitch=48)), [("bass", 48.0)])
  @debug.assert_eq(played(@score.note(64)), [("triangle", 64.0)])
}
