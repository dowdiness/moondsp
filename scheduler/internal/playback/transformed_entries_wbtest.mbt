///|
test "public transformations of identified material reach playback" {
  let source = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("source"),
    docs=[note_doc("source:0", 60.0), note_doc("source:1", 72.0)],
  )
  let changed = @identity.PatternNodeId::from_string("changed")
  let cases = [
    (source.filter_map(id=changed, f=_ => None), []),
    (source.rev(id=changed), [72, 60]),
    (
      source.degrade_by(id=changed, p=@pattern.Probability::new(1.0).unwrap()),
      [],
    ),
    (
      source.every(
        id=changed,
        n=@time.CycleCount(1),
        transformed=source.rev(
          id=@identity.PatternNodeId::from_string("changed:rev"),
        ),
      ),
      [72, 60],
    ),
    (
      source.jux(
        id=changed,
        transformed=source.rev(
          id=@identity.PatternNodeId::from_string("changed:rev"),
        ),
      ),
      [60, 72, 72, 60],
    ),
  ]
  for case in cases {
    let (changed, expected) = case
    let state = PlaybackState(grid=test_grid())
    accept(state, [source], 0)
    accept(state, [changed], 1)
    assert_eq(notes(state, 1, 2), expected)
  }
}

///|
test "authored Euclid preserves stacked notes timing and child provenance" {
  let left = @identity.PatternNodeId::from_string("left")
  let right = @identity.PatternNodeId::from_string("right")
  let pair = @identity.PatternNodeId::from_string("pair")
  let euclid = @identity.PatternNodeId::from_string("euclid")
  let snapshot = @pattern.PatternDoc::stack(id=pair, docs=[
      note_doc("left", 60.0),
      note_doc("right", 67.0),
    ])
    .euclid(
      id=euclid,
      rhythm=@pattern.EuclidRhythm::new(pulses=1, steps=2).unwrap(),
    )
    .lower()
  let state = PlaybackState(grid=test_grid())
  state.queue(PlaybackSnapshot::pattern(snapshot.looping().unwrap()))
  state.commit_pending(0L, 1L)
  let whole = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational(1L, 2L),
  )
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events = state.query_active_sourced_events(arc)
  assert_eq(
    events.map(event => pitch_of(event.event().value).unwrap().to_int()),
    [60, 67],
  )
  let children = [left, right]
  for i, sourced in events {
    let event = sourced.event()
    assert_true(event.whole == Some(whole))
    assert_true(event.part == whole)
    guard sourced.origin() is @model.VoiceOrigin::Pattern(path) else {
      fail("authored Euclid event lost its pattern origin")
    }
    assert_true(path.nodes() == [euclid, pair, children[i]])
  }
  let clipped = state.query_active_sourced_events(
    @pattern.TimeSpan(@time.Rational(1L, 4L), @time.Rational(3L, 4L)),
  )
  assert_eq(
    clipped.map(event => pitch_of(event.event().value).unwrap().to_int()),
    [60, 67],
  )
  for sourced in clipped {
    assert_true(sourced.event().whole == Some(whole))
    assert_true(
      sourced.event().part ==
      @pattern.TimeSpan(@time.Rational(1L, 4L), @time.Rational(1L, 2L)),
    )
  }
}
