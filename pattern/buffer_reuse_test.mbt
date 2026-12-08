///|
test "PlaybackPattern::query_for_entry_into matches query_for_entry and filters onsets_only" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let a = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("a"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 1L),
    key=@control.Control::Gain,
    value=0.8,
  )
  let b = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("b"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 2L),
    key=@control.Control::Gain,
    value=0.4,
  )
  let seq = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("seq"),
    docs=[a, b],
  )
  let tracked = seq.lower_tracked()
  let untracked = tracked.as_snapshot()
  let at = @pattern.Placement()
  // Mid-event arc [1/8, 1/4): event `a` is sustaining (whole = [0, 1/2)), no onset.
  let sustaining_arc = @pattern.TimeSpan(
    @time.Rational(1L, 8L),
    @time.Rational(1L, 4L),
  )
  // Onset arc [3/8, 5/8): `a` is sustaining, `b` has onset at 1/2.
  let onset_arc = @pattern.TimeSpan(
    @time.Rational(3L, 8L),
    @time.Rational(5L, 8L),
  )
  for pb in [tracked.playback(), untracked.playback()] {
    let all_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      sustaining_arc,
      at~,
      (ev, _, _, _) => ev,
      all_sustaining,
    )
    let expected_sustaining = pb.query_for_entry(0, sustaining_arc, at~, (
      ev,
      _,
      _,
      _,
    ) => ev)
    assert_eq(all_sustaining.length(), 1)
    assert_eq(expected_sustaining.length(), 1)
    assert_eq(all_sustaining[0].whole, expected_sustaining[0].whole)
    assert_eq(all_sustaining[0].part, expected_sustaining[0].part)
    assert_eq(all_sustaining[0].value, expected_sustaining[0].value)

    let onsets_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      sustaining_arc,
      at~,
      onsets_only=true,
      (ev, _, _, _) => ev,
      onsets_sustaining,
    )
    assert_eq(onsets_sustaining.length(), 0)

    let onsets_crossing : Array[@pattern.Event[@pattern.ControlMap]] = []
    pb.query_for_entry_into(
      0,
      onset_arc,
      at~,
      onsets_only=true,
      (ev, _, _, _) => ev,
      onsets_crossing,
    )
    assert_eq(onsets_crossing.length(), 1)
    assert_eq(
      onsets_crossing[0].whole,
      Some(@pattern.TimeSpan(@time.Rational(1L, 2L), @time.Rational(1L, 1L))),
    )
  }
}
