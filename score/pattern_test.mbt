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
test "pitched sample and explicit instrument lower through PatternExpr" {
  let pitched = @score.sample("ping", pitch=72.0).events()
  assert_eq(pitched.length(), 1)
  match pitched[0].value.sound {
    Play(sample, pitch~) => {
      assert_eq(sample.name(), "ping")
      assert_eq(pitch, 72.0)
    }
    _ => abort("expected Play sound for pitched sample")
  }
  let root = @score.sample("ping").events()
  assert_eq(root.length(), 1)
  match root[0].value.sound {
    Play(sample, pitch~) => {
      assert_eq(sample.name(), "ping")
      assert_eq(pitch, sample.root_pitch().midi())
    }
    _ => abort("expected Play sound for root-pitched sample")
  }
  let bass = @score.note(48.0, instrument=@sound.Instrument::bass()).events()
  assert_eq(bass.length(), 1)
  match bass[0].value.sound {
    Note(instrument, pitch~) => {
      assert_eq(instrument, @sound.Instrument::bass())
      assert_eq(pitch, 48.0)
    }
    _ => abort("expected Note sound for explicit instrument")
  }
}
