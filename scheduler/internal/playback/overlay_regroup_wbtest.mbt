///|
test "regrouping overlay keeps material clocks and publishes current provenance" {
  fn leaf(
    name : String,
    note : Int32,
    period : Int32,
  ) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    material(name, note, period)
  }
  let a = leaf("a", 60, 3)
  let b = leaf("b", 80, 4)
  let c = leaf("c", 100, 5)
  let old_root = @identity.PatternNodeId::from_string("old-layout")
  let new_root = @identity.PatternNodeId::from_string("new-layout")
  let before = @pattern.PatternDoc::stack(id=old_root, docs=[
    @pattern.PatternDoc::stack(
      id=@identity.PatternNodeId::from_string("old-group"),
      docs=[a, b],
    ),
    c,
  ]).lower()
  let after = @pattern.PatternDoc::stack(id=new_root, docs=[a, b, c]).lower()
  let control = PlaybackState(grid=test_grid())
  let edited = PlaybackState(grid=test_grid())
  for state in [control, edited] {
    state.queue(PlaybackSnapshot::pattern(before.looping().unwrap()))
    state.commit_pending(0L, 1L)
  }
  edited.queue(PlaybackSnapshot::pattern(after.looping().unwrap()))
  edited.commit_pending(1L, 1L)
  assert_false(edited.has_pending())
  assert_eq(notes(edited, 1, 8), notes(control, 1, 8))
  let arc = @pattern.TimeSpan(
    @pattern.Rational::from_int(1),
    @pattern.Rational::from_int(2),
  )
  let events = edited.query_active_sourced_events(arc)
  for event in events {
    assert_true(
      event
      .origin()
      .matches_pattern_scope(
        @model.PatternVoiceScope::PatternVoiceScope(new_root),
      ),
    )
    assert_false(
      event
      .origin()
      .matches_pattern_scope(
        @model.PatternVoiceScope::PatternVoiceScope(old_root),
      ),
    )
  }
}

///|
test "internal metadata changes do not reserve a material replacement" {
  fn id(name : String) -> @identity.PatternNodeId raise {
    @identity.PatternNodeId::from_string(name)
  }
  // One entry, addressed by the sequence node "track", whose inner stack is
  // regrouped without changing its events.
  fn track(
    body : @pattern.PatternDoc[@score.ScoreEvent],
  ) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    @pattern.PatternDoc::sequence(id=id("track"), docs=[body]).slow(
      id=id("track:slow"),
      factor=scale(3),
    )
  }
  let before = track(
    @pattern.PatternDoc::stack(id=id("chord"), docs=[
      note_doc("a", 60.0),
      note_doc("b", 64.0),
      note_doc("c", 67.0),
    ]),
  )
  let after = track(
    @pattern.PatternDoc::stack(id=id("chord"), docs=[
      @pattern.PatternDoc::stack(id=id("group"), docs=[
        note_doc("a", 60.0),
        note_doc("b", 64.0),
      ]),
      note_doc("c", 67.0),
      @pattern.PatternDoc::silence(id=id("rest")),
    ]),
  )
  let control = PlaybackState(grid=test_grid())
  let edited = PlaybackState(grid=test_grid())
  for state in [control, edited] {
    accept(state, [before], 0)
  }
  accept(edited, [after], 1)
  assert_false(edited.has_pending())
  assert_eq(notes(edited, 1, 8), notes(control, 1, 8))
}
